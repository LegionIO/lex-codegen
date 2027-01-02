# frozen_string_literal: true

module Legion
  module Extensions
    module Codegen
      module Helpers
        # Check a proposed file against the actual sibling source, not the
        # subset of its declarations that was projected into the prompt.
        module SiblingValidation
          extend self

          CROSS_FILE_BUILTIN_METHODS = %w[
            allocate ancestors clone const_defined? const_get copy dup freeze
            frozen? instance_method instance_methods method methods new respond_to?
          ].freeze

          def cross_file_api_mismatches(code:, siblings:, **)
            siblings.filter_map do |sibling|
              owner = sibling_owner_constant(sibling[:path])
              next if owner.empty?

              called = cross_file_method_calls(code: code, owner: owner)
              (called - defined_method_names(source: sibling[:source]) - CROSS_FILE_BUILTIN_METHODS).uniq
            end.flatten.compact.uniq
          end

          private

          def sibling_owner_constant(path)
            basename = ::File.basename(path.to_s, '.rb')
            return '' if basename.empty?

            basename.split(/[_-]/).map(&:capitalize).join
          end

          def cross_file_method_calls(code:, owner:)
            pattern = /\b(?:[A-Z]\w*::)*#{Regexp.escape(owner)}\.([a-z_]\w*[?!]?)/
            code.to_s.gsub(/#.*$/, '').scan(pattern).flatten.uniq
          end

          def defined_method_names(source:)
            text = source.to_s
            names = text.scan(/^ *def (?:self\.)?([a-z_]\w*[?!]?)/).flatten
            declarations = text.scan(/^ *m?attr_(?:read|write|accessor)s? +(.*)$/).flatten
            declarations.each do |decl|
              decl.split(',').each do |name|
                candidate = name.strip.delete_prefix(':')
                names << candidate if candidate.match?(/\A[a-z_]\w*[?!]?\z/)
              end
            end
            names.uniq
          end
        end
      end
    end
  end
end
