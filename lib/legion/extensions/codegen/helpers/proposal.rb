# frozen_string_literal: true

require 'prism'

module Legion
  module Extensions
    module Codegen
      module Helpers
        # Only caller-supplied source text is in scope. Neither identifiers
        # nor replacement text are ever used to access the filesystem.
        module Proposal
          def apply_proposal(sources:, edits:, **)
            return { success: false, reason: :invalid_sources } unless proposal_sources?(sources: sources)
            return { success: false, reason: :missing_edits } unless edits.is_a?(Array) && edits.any?

            ranges = Hash.new { |hash, path| hash[path] = [] }
            edits.each do |edit|
              return { success: false, reason: :invalid_edit } unless proposal_edit?(edit: edit)
              return { success: false, reason: :outside_scope } unless sources.key?(edit[:path])

              source = sources.fetch(edit[:path])
              anchor = edit.fetch(:before)
              offset = source.index(anchor)
              return { success: false, reason: :unmatched_edit } unless offset
              return { success: false, reason: :ambiguous_edit } if source.index(anchor, offset + 1)

              ranges[edit[:path]] << [offset, offset + anchor.size, edit[:after]]
            end

            revised = sources.transform_values(&:dup)
            ranges.each do |path, replacements|
              # Original positions stay valid while applying edits from the end.
              boundary = sources.fetch(path).size
              replacements.sort_by(&:first).reverse_each do |first, last, after|
                return { success: false, reason: :overlapping_edits } if last > boundary

                revised.fetch(path)[first...last] = after
                boundary = first
              end
            end
            validate_proposal(sources: sources, revised: revised)
          end

          private

          def proposal_sources?(sources:)
            return false unless sources.is_a?(Hash) && sources.any?

            sources.all? do |path, source|
              proposal_text?(text: path) && path.match?(%r{\A(?:[\w-]+/)*[\w-]+\.rb\z}) && proposal_text?(text: source)
            end
          end

          def proposal_text?(text:)
            text.is_a?(String) && text.valid_encoding? && (text.encoding == Encoding::UTF_8 || text.ascii_only?) && !text.include?("\0")
          end

          def proposal_edit?(edit:)
            return false unless edit.is_a?(Hash) && edit.size == 3 && %i[path before after].all? { |field| proposal_text?(text: edit[field]) }

            !edit[:before].strip.empty? && edit[:before] != edit[:after]
          end

          def validate_proposal(sources:, revised:)
            changed = false
            revised.each do |path, code|
              tokens = proposal_tokens(code: code)
              return { success: false, reason: :invalid_syntax } unless tokens&.any?

              changed ||= tokens != proposal_tokens(code: sources.fetch(path))
            end
            return { success: false, reason: :no_change } unless changed

            { success: true, sources: revised.transform_values(&:freeze).freeze }
          end

          def proposal_tokens(code:)
            parsed = Prism.parse_lex(code)
            return unless parsed.success?

            parsed.value.last.filter_map do |token, _|
              [token.type, token.value] unless %i[COMMENT NEWLINE IGNORED_NEWLINE EOF].include?(token.type)
            end
          end
        end
      end
    end
  end
end
