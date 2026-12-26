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

          # Show alternatives only for one ambiguous replacement. A caller
          # must select a region and resubmit its exact text to apply_proposal.
          def edit_regions(sources:, edits:, limit:, **)
            return { success: false, reason: :invalid_limit } unless limit.is_a?(Integer) && limit.positive?
            return { success: false, reason: :multiple_edits } if edits.is_a?(Array) && edits.size > 1

            result = apply_proposal(sources: sources, edits: edits)
            return { success: false, reason: :unambiguous_edit, match_count: 1 } if result[:success]
            return result.merge(match_count: 0) if result[:reason] == :unmatched_edit
            return result unless result[:reason] == :ambiguous_edit

            edit = edits.first
            source = sources.fetch(edit[:path])
            matches = match_offsets(source: source.b, anchor: edit[:before].b, limit: limit)
            return matches unless matches[:success]

            edit_choices(source: source, path: edit[:path], offsets: matches[:offsets], length: edit[:before].bytesize)
          end

          private

          # Prism offsets are bytes. Advancing a byte also counts overlapping
          # occurrences, which cannot be offered as independent choices.
          def match_offsets(source:, anchor:, limit:)
            offsets = []
            count = 0
            cursor = 0
            while (offset = source.index(anchor, cursor))
              count += 1
              offsets << offset if count <= limit
              cursor = offset + 1
            end
            return { success: false, reason: :too_many_matches, match_count: count } if count > limit
            if offsets.each_cons(2).any? { |left, right| left + anchor.bytesize > right }
              return { success: false, reason: :overlapping_edits, match_count: count }
            end

            { success: true, offsets: offsets }
          end

          def edit_choices(source:, path:, offsets:, length:)
            parsed = Prism.parse(source)
            return { success: false, reason: :invalid_syntax } unless parsed.success?

            blocks = block_locations(program: parsed.value)
            bytes = source.b
            regions = offsets.each_with_index.map do |offset, index|
              location = unique_block(bytes: bytes, blocks: blocks, offset: offset, length: length)
              return { success: false, reason: :no_unique_region, match_count: offsets.size } unless location

              source_region(source: source, path: path, location: location, line: parsed.source.line(offset), number: index + 1)
            end
            if regions.each_cons(2).any? { |left, right| left[:last_line] >= right[:first_line] }
              return { success: false, reason: :overlapping_edits, match_count: offsets.size }
            end

            { success: true, reason: :ambiguous_edit, match_count: offsets.size, regions: regions }
          end

          def source_region(source:, path:, location:, line:, number:)
            { id: "region_#{number}", path: path.dup.freeze, first_line: location.start_line, last_line: location.end_line,
              match_line: line, before: source.byteslice((location.start_offset - location.start_column)...location.end_offset) }
          end

          def block_locations(program:)
            blocks = []
            program.breadth_first_search do |node|
              blocks << node.location if region_block?(node: node)
              false
            end
            blocks.sort_by(&:length)
          end

          def region_block?(node:)
            scoped = node.is_a?(Prism::DefNode) || (node.is_a?(Prism::CallNode) && node.block.is_a?(Prism::BlockNode))
            scoped && node.location.start_line_slice.strip.empty?
          end

          def unique_block(bytes:, blocks:, offset:, length:)
            blocks.find do |location|
              first = location.start_offset - location.start_column
              next unless first <= offset && offset + length <= location.end_offset

              text = bytes.byteslice(first...location.end_offset)
              bytes.index(text) == first && !bytes.index(text, first + 1)
            end
          end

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
