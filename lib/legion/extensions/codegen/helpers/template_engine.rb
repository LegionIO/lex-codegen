# frozen_string_literal: true

require 'erb'
require 'legion/extensions/codegen/helpers/constants'

module Legion
  module Extensions
    module Codegen
      module Helpers
        class TemplateEngine
          # Growth proposals can supply bare argument names. The host invokes
          # generated methods with keywords and forwards extra task metadata.
          def self.keyword_parameters(params:, **)
            Array(params).filter_map do |parameter|
              text = parameter.to_s.strip
              next if text.start_with?('*')

              text.match?(/\A[a-z_]\w*\z/) ? "#{text}:" : text
            end
          end

          def self.ruby_string_literal(value:, **)
            text = value.to_s
            return text.dump if !text.ascii_only? || text.include?("'") || text.match?(/[[:cntrl:]]|#[@{$]/)

            "'#{text.gsub('\\') { '\\\\' }}'"
          end

          def initialize
            # no state needed
          end

          def render(template_type, variables = {})
            key = template_type.to_sym
            raise ArgumentError, "Unknown template type: #{template_type}" unless Legion::Extensions::Codegen::Helpers::Constants::TEMPLATE_MAP.key?(key)

            render_string(Legion::Extensions::Codegen::Helpers::Constants::TEMPLATE_MAP[key], variables)
          end

          def render_string(template_string, variables = {})
            ERB.new(template_string, trim_mode: '-').result(binding_with(variables))
          end

          private

          def binding_with(variables)
            ctx = Object.new
            variables.each do |key, value|
              ctx.instance_variable_set(:"@#{key}", value)
              ctx.define_singleton_method(key) { instance_variable_get(:"@#{key}") }
            end
            ctx.instance_eval { binding }
          end
        end
      end
    end
  end
end
