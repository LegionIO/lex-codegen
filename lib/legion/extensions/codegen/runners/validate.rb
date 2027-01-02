# frozen_string_literal: true

require 'prism'
require 'yaml'
require 'legion/logging'
require 'legion/extensions/codegen/helpers/constants'

module Legion
  module Extensions
    module Codegen
      module Runners
        module Validate
          include Legion::Logging::Helper
          extend self

          REQUIRED_FILES = %w[Gemfile .rubocop.yml spec/spec_helper.rb].freeze

          REQUIRED_RUBOCOP_KEYS = %w[
            AllCops
            Layout/LineLength
            Metrics/MethodLength
            Style/FrozenStringLiteralComment
          ].freeze

          REQUIRED_GEMSPEC_FIELDS = %w[name version authors email summary description homepage license].freeze

          def validate_structure(path:, **)
            return { success: false, valid: false, missing: [], present: [], error: 'Path must be a string' } unless path.is_a?(String)

            present, missing = REQUIRED_FILES.partition { |rel| ::File.file?(::File.join(path, rel)) }
            gemspec = gemspec_path(path: path)
            entry = extension_entry(path: path, gemspec: gemspec)
            version = entry&.delete_suffix('.rb')
            (gemspec ? present : missing) << '*.gemspec'
            (entry ? present : missing) << 'lib/legion/extensions/<name>.rb'
            (version && ::File.file?("#{version}/version.rb") ? present : missing) << 'lib/legion/extensions/<name>/version.rb'
            missing.concat(missing_sources(entry: entry, path: path)) if entry

            { success: missing.empty?, valid: missing.empty?, missing: missing, present: present }
          rescue IOError, SystemCallError => e
            handle_exception(e, level: :warn, operation: :validate_structure)
            { success: false, valid: false, missing: [], present: [], error: e.message }
          end

          def validate_rubocop_config(path:, **)
            rubocop_path = ::File.join(path, '.rubocop.yml')
            return { success: false, valid: false, issues: ['.rubocop.yml not found'] } unless ::File.file?(rubocop_path)

            config = YAML.safe_load_file(rubocop_path)
            return { success: false, valid: false, issues: ['Expected a RuboCop configuration mapping'] } unless config.is_a?(Hash)

            issues = []
            inherited = config['inherit_gem']
            standard = inherited.is_a?(Hash) && Array(inherited['rubocop-legion']).include?('config/lex.yml')
            unless standard
              REQUIRED_RUBOCOP_KEYS.each do |key|
                issues << "Missing key: #{key}" unless config.key?(key)
              end
            end

            target = config['AllCops']['TargetRubyVersion']&.to_s if config['AllCops'].is_a?(Hash)
            version = Legion::Extensions::Codegen::Helpers::Constants::DEFAULT_RUBY_VERSION
            issues << "AllCops/TargetRubyVersion should be #{version}" unless target == version || (standard && target.nil?)
            { success: issues.empty?, valid: issues.empty?, issues: issues }
          rescue IOError, SystemCallError, Psych::Exception => e
            handle_exception(e, level: :warn, operation: :validate_rubocop_config)
            { success: false, valid: false, issues: [e.message] }
          end

          def validate_gemspec(path:, **)
            file = gemspec_path(path: path)
            return { success: false, valid: false, issues: ['No .gemspec file found'] } unless file

            result = Prism.parse_file(file)
            return { success: false, valid: false, issues: ['Invalid gemspec syntax'], path: file } unless result.success?

            fields = gemspec_fields(program: result.value)
            issues = (REQUIRED_GEMSPEC_FIELDS - fields).map { |field| "Missing gemspec field: #{field}" }
            issues << 'Missing rubygems_mfa_required metadata' unless fields.include?('rubygems_mfa_required')
            issues << 'Missing required_ruby_version' unless fields.include?('required_ruby_version')
            { success: issues.empty?, valid: issues.empty?, issues: issues, path: file }
          rescue IOError, SystemCallError => e
            handle_exception(e, level: :warn, operation: :validate_gemspec)
            { success: false, valid: false, issues: [e.message] }
          end

          private

          def gemspec_path(path:)
            name = ::Dir.glob('*.gemspec', base: path).first
            file = ::File.join(path, name) if name
            file if file && ::File.file?(file)
          end

          def extension_entry(path:, gemspec:)
            return unless gemspec

            name = ::File.basename(gemspec, '.gemspec').delete_prefix('lex-')
            candidates = [name.tr('-', '_'), name.tr('-', '/'), name.sub('-', '/').tr('-', '_')]
            root = ::File.expand_path('lib/legion/extensions', path)
            candidates.map { |stem| ::File.join(root, "#{stem}.rb") }.find { |file| ::File.file?(file) }
          end

          # Inspect literal imports of the extension's own files. Validation never
          # requires or evaluates a proposed extension or its gemspec.
          def missing_sources(entry:, path:)
            result = Prism.parse_file(entry)
            return ['parseable extension entry point'] unless result.success?

            library = ::File.expand_path('lib', path)
            local_prefix = "#{entry.delete_suffix('.rb')}/"
            result.value.statements.body.grep(Prism::CallNode).filter_map do |call|
              next unless call.receiver.nil? && %i[require require_relative].include?(call.name)

              argument = call.arguments&.arguments&.first
              next unless argument.is_a?(Prism::StringNode)

              base = call.name == :require_relative ? ::File.dirname(entry) : library
              file = ::File.expand_path(argument.unescaped, base)
              next unless file.start_with?(local_prefix)

              file = "#{file}.rb" if ::File.extname(file).empty?
              file.delete_prefix("#{library}/") unless ::File.file?(file)
            end
          end

          def gemspec_fields(program:)
            declaration = program.statements.body.grep(Prism::CallNode).find do |node|
              node.name == :new && node.receiver&.slice&.delete_prefix('::') == 'Gem::Specification'
            end
            block = declaration&.block
            return [] unless block.is_a?(Prism::BlockNode) && block.body.is_a?(Prism::StatementsNode)
            return [] unless block.parameters.is_a?(Prism::BlockParametersNode)

            parameters = block.parameters.parameters
            return [] if !parameters || parameters.requireds.empty?

            receiver = parameters.requireds.first.slice
            block.body.body.grep(Prism::CallNode).filter_map do |call|
              assigned_field(call: call, receiver: receiver)
            end
          end

          def assigned_field(call:, receiver:)
            target = call.receiver&.slice
            if target == receiver && call.attribute_write?
              return call.name.to_s.delete_suffix('=') unless call.name == :metadata=

              hash = call.arguments.arguments.first
              return unless hash.is_a?(Prism::HashNode)

              pairs = hash.elements.grep(Prism::AssocNode)
              'rubygems_mfa_required' if pairs.any? { |pair| mfa_setting?(key: pair.key, value: pair.value) }
            elsif target == "#{receiver}.metadata" && call.name == :[]=
              key, value = call.arguments.arguments
              'rubygems_mfa_required' if mfa_setting?(key: key, value: value)
            end
          end

          def mfa_setting?(key:, value:)
            key.is_a?(Prism::StringNode) && key.unescaped == 'rubygems_mfa_required' &&
              value.is_a?(Prism::StringNode) && value.unescaped == 'true'
          end
        end
      end
    end
  end
end
