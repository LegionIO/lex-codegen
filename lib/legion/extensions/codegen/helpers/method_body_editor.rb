# frozen_string_literal: true

require 'digest/sha2'
require 'legion/extensions/codegen/helpers/proposal'

module Legion
  module Extensions
    module Codegen
      module Helpers
        # A separate opt-in from statement editing. Source is never loaded or
        # used to access the filesystem; the caller grants one exact body.
        module MethodBodyEditor
          include Legion::Extensions::Codegen::Helpers::Proposal

          def method_body_at(sources:, path:, source_sha256:, method_body:, **)
            selected = select_method_body(sources: sources, path: path, source_sha256: source_sha256, binding: method_body)
            return selected unless selected[:success]

            { success: true, path: path.dup.freeze, source_sha256: source_sha256.dup.freeze,
              method_body: method_body.transform_values { |value| value.is_a?(String) ? value.dup.freeze : value }.freeze,
              before: selected[:before].freeze, body: selected[:body].freeze }
          end

          def edit_method_body(sources:, path:, source_sha256:, method_body:, edit:, **)
            selected = select_method_body(sources: sources, path: path, source_sha256: source_sha256, binding: method_body)
            return selected unless selected[:success]
            return { success: false, reason: :invalid_edit } unless proposal_edit?(edit: edit) && edit[:path] == path && edit[:before] == selected[:before]
            return { success: false, reason: :changed_context } unless method_frame?(before: selected, after: edit[:after])

            result = apply_proposal(sources: sources, edits: [edit])
            return result unless result[:success]
            return { success: false, reason: :changed_context } unless preserved_method_body?(source: result[:sources].fetch(path),
                                                                                              selected: selected, after: edit[:after],
                                                                                              name: method_body[:method])

            { success: true, edit: edit.slice(:path, :before, :after) }
          end

          private

          def select_method_body(sources:, path:, source_sha256:, binding:)
            return { success: false, reason: :invalid_sources } unless proposal_sources?(sources: sources)
            return { success: false, reason: :outside_scope } unless sources.key?(path)
            return { success: false, reason: :invalid_method_scope } unless method_body_binding?(binding: binding) && body_checksum?(source_sha256)

            source = sources.fetch(path)
            return { success: false, reason: :stale_source } unless Digest::SHA256.hexdigest(source) == source_sha256

            parsed = Prism.parse(source)
            return { success: false, reason: :invalid_syntax } unless parsed.success?

            definition = unique_method_body(program: parsed.value, name: binding[:method])
            return { success: false, reason: :no_unique_method } unless definition
            return { success: false, reason: :unsupported_method } unless ordinary_method_body?(definition: definition)
            return { success: false, reason: :invalid_method_scope } unless binding.values_at(:first_line, :last_line) ==
                                                                            [definition.location.start_line, definition.location.end_line]

            selected = method_body_parts(source: source, definition: definition)
            return { success: false, reason: :ambiguous_edit } unless source.index(selected[:before]) == source.rindex(selected[:before])
            return { success: false, reason: :stale_method_scope } unless Digest::SHA256.hexdigest(selected[:before]) == binding[:region_sha256] &&
                                                                          Digest::SHA256.hexdigest(selected[:body]) == binding[:body_sha256]

            selected.merge(success: true)
          end

          def method_body_binding?(binding:)
            return false unless binding in { method: String, first_line: Integer, last_line: Integer,
                                             region_sha256: String, body_sha256: String, **nil }

            proposal_text?(text: binding[:method]) && !binding[:method].empty? && binding[:first_line].positive? &&
              binding[:last_line] > binding[:first_line] && body_checksum?(binding[:region_sha256]) && body_checksum?(binding[:body_sha256])
          end

          def body_checksum?(value)
            value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
          end

          def unique_method_body(program:, name:)
            methods = []
            program.breadth_first_search do |node|
              methods << node if node.is_a?(Prism::DefNode) && node.name.to_s == name
              false
            end
            methods.first if methods.one?
          end

          def ordinary_method_body?(definition:)
            body = definition.body
            return false unless definition.end_keyword_loc && definition.location.start_line_slice.strip.empty?
            return false unless body.is_a?(Prism::StatementsNode) && body.body.any?

            # Heredoc content can lie outside the apparent expression range.
            # Only a complete, independently parseable slice is editable.
            Prism.parse(body.slice, scopes: [definition.locals]).success?
          end

          def method_body_parts(source:, definition:)
            location = definition.location
            first = location.start_offset - location.start_column
            body = definition.body.location
            { before: source.byteslice(first...location.end_offset), body: body.slice,
              prefix: source.byteslice(first...body.start_offset), suffix: source.byteslice(body.end_offset...location.end_offset),
              start_offset: first }
          end

          def method_frame?(before:, after:)
            after.bytesize >= before[:prefix].bytesize + before[:suffix].bytesize &&
              after.start_with?(before[:prefix]) && after.end_with?(before[:suffix])
          end

          def preserved_method_body?(source:, selected:, after:, name:)
            parsed = Prism.parse(source)
            return false unless parsed.success?

            definition = unique_method_body(program: parsed.value, name: name)
            return false unless definition && ordinary_method_body?(definition: definition)

            revised = method_body_parts(source: source, definition: definition)
            revised[:start_offset] == selected[:start_offset] && revised[:before] == after &&
              revised[:prefix] == selected[:prefix] && revised[:suffix] == selected[:suffix]
          end
        end
      end
    end
  end
end
