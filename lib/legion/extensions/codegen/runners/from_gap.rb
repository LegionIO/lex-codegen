# frozen_string_literal: true

require 'securerandom'
require 'fileutils'
require 'timeout'
require 'legion/logging'
require 'legion/settings'
require 'legion/extensions/codegen/helpers/tier_classifier'
require 'legion/extensions/codegen/helpers/generated_registry'

module Legion
  module Extensions
    module Codegen
      module Runners
        module FromGap
          include Legion::Logging::Helper
          extend self

          CHAT_OPTIONS = %i[provider instance model maximum_attempts max_tokens].freeze

          # Bounded projection of native retry diagnostics from the producer.
          # Only actually returned status/reason/error/missing_methods are projected;
          # no author hints, sealed values, or invented prose.
          FEEDBACK_REASON_LIMIT  = 128
          FEEDBACK_ERROR_LIMIT   = 4096
          FEEDBACK_METHOD_LIMIT  = 16
          FEEDBACK_NAME_LIMIT    = 128
          FEEDBACK_HISTORY_LIMIT = 3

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

          def generate(gap: nil, **opts)
            registry = Legion::Extensions::Codegen::Helpers::GeneratedRegistry
            identity = gap || normalize_gap_event(payload: opts).merge(opts.slice(*registry::IDENTITY_FIELDS, :generation_id))
            return registry.reconcile(generation: identity) if gap.nil? || identity.key?(:generation_id) || registry.managed?(generation: identity)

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
            raise if gap.nil? || identity.key?(:generation_id) || registry.managed?(generation: identity)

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

            require 'legion/extensions/codegen/helpers/sibling_validation'
            missing = Legion::Extensions::Codegen::Helpers::SiblingValidation.cross_file_api_mismatches(code: code, siblings: siblings)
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

          def normalize_gap_event(payload:, **)
            {
              id:               payload[:gap_id] || payload[:id],
              type:             (payload[:gap_type] || payload[:type])&.to_sym,
              intent:           payload[:intent],
              occurrence_count: payload[:occurrence_count] || 1,
              priority:         payload[:priority] || 0.5,
              metadata:         payload[:metadata] || {}
            }
          end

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
            feedback = repair_feedback_section(gap[:repair_feedback])
            prompt = "#{prompt}#{feedback}" if feedback
            return prompt if siblings.empty?

            require 'legion/extensions/codegen/helpers/sibling_context'
            prompt + Legion::Extensions::Codegen::Helpers::SiblingContext.sibling_api_contract(siblings: siblings)
          end

          def repair_feedback_section(entries)
            return unless entries.is_a?(Array) && entries.any?

            projected = entries.last(FEEDBACK_HISTORY_LIMIT).filter_map { |entry| project_feedback_entry(entry) }
            return if projected.empty?

            lines = ["Previous repair attempts failed (#{projected.size} prior):"]
            projected.each do |entry|
              lines << "  Attempt #{entry[:attempt]}: status=#{entry[:status]} reason=#{entry[:reason]}"
              lines << "    Error: #{entry[:error]}" if entry[:error]
              lines << "    Missing methods: #{entry[:missing_methods].join(', ')}" if entry[:missing_methods]&.any?
            end
            "\n#{lines.join("\n")}\n"
          end

          def project_feedback_entry(entry)
            return unless entry.is_a?(Hash)

            attempt = entry[:attempt]
            return unless attempt.is_a?(Integer) && attempt.positive?

            reason = safe_utf8_prefix(entry[:reason].to_s, FEEDBACK_REASON_LIMIT)
            return if reason.empty?

            projected = { attempt: attempt, status: safe_utf8_prefix(entry[:status].to_s, FEEDBACK_REASON_LIMIT), reason: reason }

            error = entry[:error]
            projected[:error] = safe_utf8_prefix(error.to_s, FEEDBACK_ERROR_LIMIT) if error.is_a?(String) && !error.empty?

            methods = entry[:missing_methods]
            if methods.is_a?(Array)
              safe = methods.first(FEEDBACK_METHOD_LIMIT).select { |m| m.is_a?(String) && m.bytesize <= FEEDBACK_NAME_LIMIT && !m.empty? }
              projected[:missing_methods] = safe unless safe.empty?
            end

            projected
          end

          def safe_utf8_prefix(text, limit)
            encoded = text.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
            return encoded if encoded.bytesize <= limit

            truncated = encoded.b[0, limit].force_encoding(Encoding::UTF_8)
            truncated = truncated.scrub('') unless truncated.valid_encoding?
            truncated
          end

          def sibling_sources(gap)
            Array(gap[:target_sources]).drop(1).select { |entry| entry.is_a?(Hash) && entry[:path].is_a?(String) }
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
