# frozen_string_literal: true

require 'securerandom'
require 'fileutils'
require 'timeout'
require 'legion/logging'
require 'legion/settings'
require 'legion/extensions/codegen/helpers/tier_classifier'

module Legion
  module Extensions
    module Codegen
      module Runners
        module FromGap
          include Legion::Logging::Helper
          extend self

          CHAT_OPTIONS = %i[provider instance model maximum_attempts max_tokens].freeze

          # Ruby-level methods any class or module receiver legitimately exposes;
          # a proposal may call these on a sibling namespace without the file defining them.
          CROSS_FILE_BUILTIN_METHODS = %w[
            allocate ancestors clone const_defined? const_get copy dup freeze
            frozen? instance_method instance_methods method methods new respond_to?
          ].freeze

          STUB_IMPLEMENTATION_INSTRUCTIONS = <<~INSTRUCTIONS
            You are a Ruby code generator for LegionIO cognitive extensions.
            You receive a stub Ruby file and a description of the extension's purpose.
            Replace stub method bodies with real implementations.

            Rules:
            - Return ONLY the complete Ruby file content, no markdown fencing, no explanation
            - Keep the exact module/class/method structure and signatures
            - Keep `# frozen_string_literal: true` on line 1
            - Runner methods must return `{ success: true/false, ... }` hashes
            - Use in-memory state only (instance variables, no database, no external APIs)
            - Helper classes may use initialize for state setup
            - Follow Ruby style: 2-space indent, snake_case methods
            - Do not add require statements
            - Do not add new comments unless the logic is non-obvious; keep existing comments (including `# frozen_string_literal: true` on line 1)
          INSTRUCTIONS

          def generate(gap:, **opts)
            tier = Legion::Extensions::Codegen::Helpers::TierClassifier.classify(gap: gap)
            case gap[:type].to_sym
            when :existing_file
              generate_existing_file(gap: gap, **opts.slice(*CHAT_OPTIONS))
            else
              case tier
              when :simple
                generate_runner_method(gap: gap, **opts.slice(*CHAT_OPTIONS))
              when :complex
                generate_full_extension(gap: gap)
              else
                { success: false, reason: :unknown_tier, tier: tier }
              end
            end
          rescue IOError, SystemCallError, Timeout::Error => e
            handle_exception(e, level: :warn, operation: :generate)
            { success: false, reason: :generation_error, error: e.message }
          end

          def generate_runner_method(gap:, **opts)
            return { success: false, reason: :llm_unavailable } unless llm_available?

            generation_id = "gen_#{SecureRandom.hex(8)}"
            prompt = build_runner_prompt(gap)

            log.unknown 'action=gaia_llm_call source=lex-codegen operation=generate_runner_method api=chat ' \
                        "input_bytes=#{prompt.bytesize} generation_id=#{generation_id}"
            response = llm_chat(
              message: prompt, tools: [], tool_choice: { mode: :none }, debate: false, **opts.slice(*CHAT_OPTIONS),
              caller: { source: 'lex-codegen', extension: 'lex-codegen', component: 'from_gap', operation: 'generate_runner_method',
                        requested_by: { type: :service, identity: 'codegen', credential: :internal } }
            )

            code = response_content(response: response)
            return { success: false, reason: :llm_empty_response } unless code

            spec_code = generate_companion_spec
            file_path = write_generated_file(generation_id, code)
            spec_path = write_generated_file("#{generation_id}_spec", spec_code)

            {
              success:       true,
              generation_id: generation_id,
              gap_id:        gap[:id],
              gap_type:      gap[:type],
              tier:          :simple,
              file_path:     file_path,
              spec_path:     spec_path,
              code:          code,
              spec_code:     spec_code
            }
          rescue IOError, SystemCallError, Timeout::Error, Legion::LLM::LLMError => e
            handle_exception(e, level: :warn, operation: :generate_runner_method, generation_id: generation_id)
            { success: false, reason: :generation_failed, error: e.message }
          end

          def generate_existing_file(gap:, **opts)
            return { success: false, reason: :llm_unavailable } unless llm_available?

            sources = Array(gap[:target_sources]).grep(Hash)
            target = sources.first
            return { success: false, reason: :target_path_missing } unless target.is_a?(Hash)

            siblings = sibling_sources(gap)

            generation_id = "gen_edit_#{SecureRandom.hex(8)}"
            prompt = existing_file_prompt(gap: gap, target: target)
            response = llm_chat(
              message: prompt, tools: [], tool_choice: { mode: :none }, debate: false, **opts.slice(*CHAT_OPTIONS),
              caller: { source: 'lex-codegen', extension: 'lex-codegen', component: 'from_gap',
                        operation: 'generate_existing_file',
                        requested_by: { type: :service, identity: 'codegen', credential: :internal } }
            )
            code = response_content(response: response)
            return { success: false, reason: :llm_empty_response } unless code

            syntax_error = ruby_syntax_error(code)
            return { success: false, reason: :invalid_ruby, error: syntax_error } if syntax_error

            missing = cross_file_api_mismatches(code: code, siblings: siblings)
            return { success: false, reason: :cross_file_api_mismatch, missing_methods: missing } unless missing.empty?

            {
              success: true, generation_id: generation_id, gap_id: gap[:id], gap_type: gap[:type],
              tier: :existing_file, file_path: write_generated_file(generation_id, code),
              target_path: target[:path], code: code
            }
          rescue IOError, SystemCallError, Timeout::Error, Legion::LLM::LLMError => e
            handle_exception(e, level: :warn, operation: :generate_existing_file, generation_id: generation_id)
            { success: false, reason: :generation_failed, error: e.message }
          end

          def generate_full_extension(gap:, **)
            name = derive_extension_name(gap[:intent])

            result = Legion::Extensions::Codegen::Runners::Generate.scaffold_extension(
              name:           name,
              module_name:    camelize(name),
              description:    "Auto-generated extension for: #{gap[:intent]}",
              runner_methods: [{ name: 'handle', params: %w[payload] }]
            )

            return result unless result[:success]

            {
              success:       true,
              generation_id: "gen_ext_#{SecureRandom.hex(8)}",
              gap_id:        gap[:id],
              gap_type:      gap[:type],
              tier:          :complex,
              file_path:     result[:path],
              extension:     name
            }
          rescue IOError, SystemCallError, Timeout::Error => e
            handle_exception(e, level: :warn, operation: :generate_full_extension)
            { success: false, reason: :scaffold_failed, error: e.message }
          end

          def implement_stub(file_path:, context:, **opts)
            return { success: false, reason: :llm_unavailable } unless llm_available?
            return { success: false, reason: :path_not_allowed } unless allowed_stub_path?(file_path)

            stub_content = ::File.read(file_path)
            prompt = stub_implementation_prompt(stub_content, context)

            log.unknown 'action=gaia_llm_call source=lex-codegen operation=implement_stub api=chat ' \
                        "input_bytes=#{prompt.bytesize} extension=#{context[:name]}"
            response = llm_chat(
              message: prompt, system: STUB_IMPLEMENTATION_INSTRUCTIONS, tools: [], tool_choice: { mode: :none }, debate: false,
              **opts.slice(*CHAT_OPTIONS),
              caller: { source: 'lex-codegen', extension: 'lex-codegen', component: 'from_gap', operation: 'implement_stub',
                        requested_by: { type: :service, identity: 'codegen', credential: :internal } }
            )

            code = extract_code(response_content(response: response))
            return { success: false, reason: :llm_empty_response } if code.nil? || code.strip.empty?

            { success: true, code: code, file_path: file_path }
          rescue IOError, SystemCallError, Timeout::Error, Legion::LLM::LLMError => e
            handle_exception(e, level: :warn, operation: :implement_stub)
            { success: false, reason: :generation_error, error: e.message }
          end

          private

          def llm_available?
            # The host can load its optional LLM after Codegen. Version 0.16.61
            # introduced one-shot keyword chat with tool and debate options.
            return false unless defined?(Legion::LLM::Helper) && defined?(Legion::LLM::VERSION)
            return false if Gem::Version.new(Legion::LLM::VERSION) < Gem::Version.new('0.16.61')

            extend Legion::LLM::Helper unless is_a?(Legion::LLM::Helper)
            llm_connected?
          end

          def response_content(response:)
            # Native Data responses expose a message hash. Older adapters return
            # either a content hash or an object with a content reader.
            text = case response
                   in { message: message } then message[:content] if message.is_a?(Hash)
                   in { content: content } then content
                   in Hash | nil then nil
                   else response.content
                   end
            text if text.is_a?(String) && text.valid_encoding? && !text.strip.empty?
          end

          def allowed_stub_path?(file_path)
            return false unless file_path&.end_with?('.rb')

            begin
              allowed_root = ::File.realpath(output_dir)
            rescue Errno::ENOENT, Errno::EACCES => e
              handle_exception(e, level: :warn, operation: :resolve_output_dir)
              allowed_root = ::File.expand_path(output_dir)
            end

            begin
              # Disallow direct symlink files to avoid exfiltrating arbitrary targets
              return false if ::File.lstat(file_path).symlink?

              resolved = ::File.realpath(file_path)
            rescue Errno::ENOENT, Errno::EACCES => e
              handle_exception(e, level: :warn, operation: :resolve_stub_path, file_path: file_path)
              return false
            end

            resolved == allowed_root || resolved.start_with?(allowed_root + ::File::SEPARATOR)
          end

          def build_runner_prompt(gap)
            <<~PROMPT
              Generate a Ruby module for the LegionIO framework that handles this capability:
              Intent: "#{gap[:intent]}"
              Gap type: #{gap[:type]}

              Requirements:
              - Module under Legion::Generated namespace
              - Use `extend self` pattern
              - Each public method returns { success: true/false, ... } hash
              - Use keyword arguments
              - Include frozen_string_literal comment
              - No shell execution, eval, or unsafe operations
              - Keep it minimal and focused

              Return ONLY the Ruby code, no markdown fencing.
            PROMPT
          end

          def existing_file_prompt(gap:, target:)
            siblings = sibling_sources(gap)
            prompt = <<~PROMPT
              Edit the existing Ruby file below to fix the reported GitHub issue.
              Return ONLY the complete revised file, with no markdown fencing or explanation.
              Preserve the relative path, module structure, public APIs, and frozen-string-literal comment.
              Issue requirement: #{gap[:intent]}
              Reproduction and failing scenario:
              #{gap[:repro]}
              Target file: #{target[:path]}
              Existing file:
              #{target[:source]}
            PROMPT
            return prompt if siblings.empty?

            prompt + sibling_api_contract(siblings)
          end

          def sibling_api_contract(siblings)
            entries = siblings.map do |sibling|
              methods = defined_method_lines(sibling[:source])
              entry = "Sibling file: #{sibling[:path]}#{"\n#{methods.join("\n")}" unless methods.empty?}"
              if Array(sibling[:api_removed]).any?
                entry << "\nThis sibling's earlier proposal REMOVED these previously defined methods: #{Array(sibling[:api_removed]).join(', ')}."
                entry << ' Do not call them; use only the methods listed above.'
              end
              entry << "\nThis sibling's earlier proposal ADDED these new methods: #{Array(sibling[:api_added]).join(', ')}." if Array(sibling[:api_added]).any?

              entry
            end
            <<~PROMPT
              This issue spans multiple files. The sibling files below belong to the same change and are read-only context.
              If your edit calls or references an API owned by a sibling file, use exactly the names and signatures listed for that file.
              Do not invent, rename, or re-declare sibling methods inside the target file.
              #{entries.join("\n")}
            PROMPT
          end

          def defined_method_lines(source)
            source.to_s.lines.grep(/^ *def [A-Za-z_]/).map do |line|
              line.strip.sub(/\s+\|.*\z/, '')
            end
          end

          def sibling_sources(gap)
            Array(gap[:target_sources]).drop(1).select { |entry| entry.is_a?(Hash) && entry[:path].is_a?(String) }
          end

          # A proposal is incoherent when it calls a method on a sibling file's owner
          # constant (derived from the file name) that the sibling source does not define.
          # A provided source is the sibling's own earlier proposal when one exists,
          # otherwise the file on disk.
          def cross_file_api_mismatches(code:, siblings:)
            siblings.filter_map do |sibling|
              owner = sibling_owner_constant(sibling[:path])
              next if owner.empty?

              called = cross_file_method_calls(code: code, owner: owner)
              (called - defined_method_names(sibling[:source]) - CROSS_FILE_BUILTIN_METHODS).uniq
            end.flatten.compact.uniq
          end

          def sibling_owner_constant(path)
            basename = ::File.basename(path.to_s, '.rb')
            return '' if basename.empty?

            basename.split(/[_-]/).map(&:capitalize).join
          end

          def cross_file_method_calls(code:, owner:)
            pattern = /\b(?:[A-Z]\w*::)*#{Regexp.escape(owner)}\.([a-z_]\w*[?!]?)/
            code.to_s.gsub(/#.*$/, '').scan(pattern).flatten.uniq
          end

          def defined_method_names(source)
            text = source.to_s
            names = text.scan(/^ *def (?:self\.)?([a-z_]\w*[?!]?)/).flatten
            text.scan(/^ *m?attr_(?:read|write|accessor)s? +(.*)$/).each do |decl|
              decl.split(',').each do |name|
                candidate = name.strip.delete_prefix(':')
                names << candidate if candidate.match?(/\A[a-z_]\w*[?!]?\z/)
              end
            end
            names.uniq
          end

          # A truncated or malformed response is a generation failure, never an artifact.
          def ruby_syntax_error(code)
            RubyVM::InstructionSequence.compile(code)
            nil
          rescue SyntaxError, ArgumentError => e
            e.message
          end

          def generate_companion_spec
            <<~SPEC
              # frozen_string_literal: true

              RSpec.describe 'Generated handler' do
                it 'needs a reviewed example with an input and expected result'
              end
            SPEC
          end

          def write_generated_file(name, content)
            dir = output_dir
            FileUtils.mkdir_p(dir)
            path = File.join(dir, "#{name}.rb")
            File.write(path, content)
            path
          end

          def output_dir
            # The optional LLM host ships MCP, which owns this shared path.
            # Avoid loading its settings for standalone template and validation calls.
            require 'legion/mcp/settings'
            ::File.expand_path(Legion::Settings[:codegen][:self_generate][:runner_method][:output_dir])
          end

          def derive_extension_name(intent)
            intent.to_s.downcase.gsub(/[^a-z0-9]+/, '_').gsub(/^_|_$/, '')[0..30]
          end

          def camelize(name)
            name.split('_').map(&:capitalize).join
          end

          def stub_implementation_prompt(stub_content, context)
            parts = ['Implement this LegionIO extension file.']
            parts << "Extension: #{context[:name]}"
            parts << "Category: #{context[:category]}"
            parts << "Description: #{context[:description]}"
            parts << "Metaphor: #{context[:metaphor]}" if context[:metaphor]
            parts << ''
            parts << 'Current stub:'
            parts << stub_content
            parts.join("\n")
          end

          def extract_code(content)
            return nil if content.nil?

            code = if content.match?(/```ruby\s*\r?\n/)
                     content.match(/```ruby\s*\r?\n(.*?)```/m)&.captures&.first || content
                   elsif content.match?(/```\s*\r?\n/)
                     content.match(/```\s*\r?\n(.*?)```/m)&.captures&.first || content
                   else
                     content
                   end
            "#{code.strip}\n"
          end
        end
      end
    end
  end
end
