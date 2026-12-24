# frozen_string_literal: true

require 'legion/extensions/codegen/helpers/proposal'

module Legion
  module Extensions
    module Codegen
      module Helpers
        # A line number is descriptive only. Always recheck the approved
        # block and its exact source before presenting or changing a statement.
        module StatementEditor
          include Legion::Extensions::Codegen::Helpers::Proposal

          # The caller verifies public declarations. Each choice replaces only
          # the member token, using the entire statement as the literal anchor.
          def member_edits(sources:, path:, line:, names:, **)
            return { success: false, reason: :invalid_sources } unless proposal_sources?(sources: sources)
            return { success: false, reason: :outside_scope } unless sources.key?(path)
            return { success: false, reason: :invalid_line } unless line.is_a?(Integer) && line.positive?
            return { success: false, reason: :invalid_member } unless valid_member_names?(names: names)

            source = sources.fetch(path)
            parsed = Prism.parse(source)
            return { success: false, reason: :invalid_syntax } unless parsed.success?

            call = member_call(program: parsed.value, line: line)
            return { success: false, reason: :invalid_location } unless call && names.include?(call.message)

            text = call.slice
            return { success: false, reason: :ambiguous_edit } unless source.index(text) == source.rindex(text)

            # Prism offsets count bytes. Keep even a multibyte receiver intact.
            start = call.location.start_offset
            head = text.byteslice(0, call.message_loc.start_offset - start)
            tail = text.byteslice((call.message_loc.end_offset - start)..)
            # In sink.emit!value a plain replacement would absorb the argument.
            return { success: false, reason: :invalid_location } unless tail.empty? || tail.start_with?('(', ' ', "\t")

            choices = (names - [call.message]).to_h do |name|
              [name, { path: path, before: text, after: head + name + tail }]
            end
            { success: true, statement: { id: 'statement_1', line: line, text: text }, choices: choices }
          end

          # An independently reported location can select one statement without
          # requiring a preceding unsuccessful edit.
          def statement_at(sources:, path:, line:, **)
            return { success: false, reason: :invalid_sources } unless proposal_sources?(sources: sources)
            return { success: false, reason: :outside_scope } unless sources.key?(path)
            return { success: false, reason: :invalid_line } unless line.is_a?(Integer) && line.positive?

            source = sources.fetch(path)
            parsed = Prism.parse(source)
            return { success: false, reason: :invalid_syntax } unless parsed.success?

            block = block_locations(program: parsed.value).find { |item| item.start_line < line && line < item.end_line }
            return { success: false, reason: :no_unique_region } unless block

            region = source_region(source: source, path: path, location: block, line: line, number: 1)
            body = region_body(sources: sources, region: region)
            return { success: false, reason: :no_unique_region } unless body

            matches = statement_choices(body: body, region: region).select { |row| row[:line] == line }
            return { success: false, reason: :no_unique_statement } unless matches.one?

            { success: true, region: region, statement: matches.first }
          end

          def statement_regions(sources:, region:, limit:, **)
            return { success: false, reason: :invalid_limit } unless limit.is_a?(Integer) && limit.positive?

            body = region_body(sources: sources, region: region)
            return { success: false, reason: :invalid_region } unless body

            statements = statement_choices(body: body, region: region)
            return { success: false, reason: :no_statements } if statements.empty?
            return { success: false, reason: :too_many_statements } if statements.size > limit

            { success: true, statements: statements }
          end

          def edit_statement(sources:, region:, statement_id:, operation:, code:, **)
            return { success: false, reason: :invalid_operation } unless %w[replace insert_after].include?(operation)
            return { success: false, reason: :invalid_statement } unless single_statement?(code: code)

            body = region_body(sources: sources, region: region)
            return { success: false, reason: :invalid_region } unless body

            target = statement_choices(body: body, region: region).find { |choice| choice[:id] == statement_id }
            return { success: false, reason: :unknown_statement } unless target

            replacement = code.strip
            after = revised_block(region: region, target: target, operation: operation, code: replacement)
            edit = region.slice(:path, :before).merge(after: after)
            result = apply_proposal(sources: sources, edits: [edit])
            return result unless result[:success]

            revised = region.merge(before: after, last_line: region[:last_line] + (operation == 'insert_after' ? 1 : 0))
            updated = region_body(sources: result[:sources], region: revised, unique: false)
            unless preserved?(before: body, after: updated, target: target, operation: operation, code: replacement)
              return { success: false, reason: :changed_context }
            end

            { success: true, edit: edit }
          end

          private

          def valid_member_names?(names:)
            names.is_a?(Array) && names.size > 1 && names.uniq == names &&
              names.all? { |name| name.is_a?(String) && name.ascii_only? && name.match?(/\A[a-z_]\w*[?!]?\z/) }
          end

          def member_call(program:, line:)
            call = nil
            program.breadth_first_search do |node|
              next false unless node.is_a?(Prism::StatementsNode)

              call = node.body.find do |entry|
                site = entry.location
                site.start_line == line && site.end_line == line && site.slice_lines.strip == entry.slice
              end
            end
            return unless call.is_a?(Prism::CallNode) && call.call_operator == '.' && !call.block && call.message == call.name.name

            receiver = call.receiver
            return unless receiver.is_a?(Prism::LocalVariableReadNode) || (receiver.is_a?(Prism::CallNode) && receiver.variable_call?)

            # A heredoc opener alone can span the call's entire location.
            call if single_statement?(code: call.slice)
          end

          def region_body(sources:, region:, unique: true)
            return unless proposal_sources?(sources: sources) && valid_region?(region: region)

            source = sources[region[:path]]
            return unless source
            return if unique && source.index(region[:before]) != source.rindex(region[:before])

            parsed = Prism.parse(source)
            return unless parsed.success?

            scope = parsed.value.breadth_first_search do |node|
              next false unless region_block?(node: node)

              location = node.location
              location.start_line == region[:first_line] && location.end_line == region[:last_line] &&
                location.start_line_slice + location.slice == region[:before]
            end
            statements = scope.is_a?(Prism::CallNode) ? scope.block.body : scope&.body
            statements.body if statements.is_a?(Prism::StatementsNode)
          end

          def valid_region?(region:)
            return false unless region in { id: String, path: String, before: String, first_line: Integer, last_line: Integer, match_line: Integer, **nil }
            return false unless region[:id].ascii_only? && region[:id].match?(/\Aregion_[1-9]\d*\z/) && proposal_text?(text: region[:before])

            region[:match_line].between?(region[:first_line], region[:last_line])
          end

          def statement_choices(body:, region:)
            choices = []
            body.each do |node|
              location = node.location
              next unless location.start_line == location.end_line && location.start_line > region[:first_line] && location.end_line < region[:last_line]
              next unless location.slice_lines.strip == node.slice && single_statement?(code: node.slice)

              choices << { id: "statement_#{choices.size + 1}", line: location.start_line, text: node.slice }
            end
            choices
          end

          def single_statement?(code:)
            return false unless proposal_text?(text: code) && !code.match?(/[\r\n]/)

            text = code.strip
            parsed = Prism.parse_lex(text)
            program, tokens = parsed.value
            body = program.statements.body
            parsed.success? && body.one? && body.first.slice == text && tokens.none? { |token, _| token.type == :SEMICOLON }
          end

          def revised_block(region:, target:, operation:, code:)
            lines = region[:before].lines
            index = target[:line] - region[:first_line]
            line = lines.fetch(index)
            if operation == 'replace'
              lines[index] = line.sub(target[:text]) { code }
            else
              lines.insert(index + 1, "#{line[/\A[ \t]*/]}#{code}#{line[/\r?\n\z/]}")
            end
            lines.join
          end

          def preserved?(before:, after:, target:, operation:, code:)
            return false unless after

            expected = before.dup
            index = expected.index { |node| node.location.start_line == target[:line] }
            if operation == 'replace'
              expected[index] = code
            else
              expected.insert(index + 1, code)
            end
            expected.size == after.size && expected.zip(after).all? do |prior, current|
              prior.is_a?(String) ? current.slice == prior : (current in ^prior)
            end
          end
        end
      end
    end
  end
end
