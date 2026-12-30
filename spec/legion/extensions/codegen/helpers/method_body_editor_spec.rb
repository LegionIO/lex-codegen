# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Client, 'method body editing' do
  subject(:client) { described_class.new }

  let(:path) { 'lib/widget.rb' }
  let(:source) do
    <<~RUBY
      module Widget
        # résumé stays outside the method
        def self.describe(items:, **)
          count = items.length
          { count: count }
        end

        def self.other
          :untouched
        end
      end
    RUBY
  end
  let(:sources) { { path => source, 'lib/neighbor.rb' => "raise 'data only'\n" }.freeze }
  let(:before) { source.lines[2..5].join.chomp }
  let(:body) { "count = items.length\n    { count: count }" }
  let(:replacement) { "count = items.length\n    note = :generic\n    { count: count, note: note }" }
  let(:binding) { binding_for(source) }
  let(:arguments) { { sources: sources, path: path, source_sha256: checksum(source), method_body: binding } }
  let(:edit) { { path: path, before: before, after: before.sub(body, replacement) } }

  def checksum(text)
    Digest::SHA256.hexdigest(text)
  end

  def binding_for(text, name: 'describe')
    definition = Prism.parse(text).value.breadth_first_search { |node| node.is_a?(Prism::DefNode) && node.name.to_s == name }
    location = definition.location
    region = text.byteslice((location.start_offset - location.start_column)...location.end_offset)
    { method: name, first_line: location.start_line, last_line: location.end_line,
      region_sha256: checksum(region), body_sha256: checksum(definition.body&.slice || '') }
  end

  it 'presents the exact literal method and its body without loading any source' do
    result = client.method_body_at(**arguments)
    expect(result).to eq(success: true, path: path, source_sha256: checksum(source), method_body: binding, before: before, body: body)
    expect(result[:before]).to be_frozen
    expect(result[:body]).to be_frozen
  end

  it 'assembles a multiline body edit through the normal public proposal path' do
    checked = client.edit_method_body(**arguments, edit: edit)
    expect(checked).to eq(success: true, edit: edit)
    result = client.apply_proposal(sources: sources, edits: [checked.fetch(:edit)])
    expect(result.fetch(:sources)).to eq(sources.merge(path => source.sub(before, edit[:after])))
    expect(sources.fetch(path)).to eq(source)
  end

  it 'retains Unicode, CRLF, neighboring methods and every source byte outside the body' do
    text = source.gsub("\n", "\r\n")
    scope = binding_for(text)
    input = sources.merge(path => text)
    selected = client.method_body_at(sources: input, path: path, source_sha256: checksum(text), method_body: scope)
    after = selected.fetch(:before).sub('{ count: count }', "{ count: count, label: '東京' }")
    proposal = { path: path, before: selected[:before], after: after }
    checked = client.edit_method_body(sources: input, path: path, source_sha256: checksum(text), method_body: scope, edit: proposal)
    expect(checked).to include(success: true)
    applied = client.apply_proposal(sources: input, edits: [checked.fetch(:edit)])
    expect(applied.fetch(:sources)).to eq(input.merge(path => text.sub('{ count: count }', "{ count: count, label: '東京' }")))
  end

  it 'requires the complete original method as the unique literal anchor' do
    [edit.merge(before: body), edit.merge(path: 'lib/neighbor.rb'), edit.merge(extra: 'unapproved')].each do |candidate|
      expect(client.edit_method_body(**arguments, edit: candidate)).to include(success: false)
    end
    expect(client.edit_method_body(**arguments, edit: edit.merge(after: replacement))).to include(success: false)
  end

  it 'rejects changes to receiver, name, parameters, leading bytes or closing delimiter' do
    [before.sub('self.describe', 'other.describe'), before.sub('describe', 'renamed'), before.sub('items:', 'items: []'),
     " #{edit[:after]}", "#{edit[:after]}\n", edit[:after].sub(/end\z/, 'end # changed')].each do |after|
      expect(client.edit_method_body(**arguments, edit: edit.merge(after: after))).to include(success: false)
    end
  end

  it 'rejects valid Ruby that escapes the selected method body into another definition' do
    escaped = before.sub(body, "count = 1\n  end\n  def self.injected\n    :outside")
    expect(Prism.parse(source.sub(before, escaped))).to be_success
    expect(client.edit_method_body(**arguments, edit: edit.merge(after: escaped))).to eq(success: false, reason: :changed_context)
  end

  it 'rejects malformed syntax and token-equivalent formatting changes' do
    invalid = edit.merge(after: before.sub(body, 'unfinished('))
    expect(client.edit_method_body(**arguments, edit: invalid)).to eq(success: false, reason: :invalid_syntax)
    unchanged = edit.merge(after: before.sub('count =', 'count  ='))
    expect(client.edit_method_body(**arguments, edit: unchanged)).to eq(success: false, reason: :no_change)
  end

  it 'rechecks source, full region and body digests and the complete method span' do
    [binding.merge(region_sha256: '0' * 64), binding.merge(body_sha256: '0' * 64), binding.merge(first_line: 2),
     binding.merge(last_line: 5), binding.merge(method: 'missing'), binding.merge(extra: 'unapproved')].each do |scope|
      expect(client.method_body_at(**arguments, method_body: scope)).to include(success: false)
      expect(client.edit_method_body(**arguments, method_body: scope, edit: edit)).to include(success: false)
    end
    expect(client.method_body_at(**arguments, source_sha256: '0' * 64)).to eq(success: false, reason: :stale_source)
    expect(client.edit_method_body(**arguments, source_sha256: '0' * 64, edit: edit)).to eq(success: false, reason: :stale_source)
  end

  it 'rejects malformed grants and source maps without raising or reading paths' do
    [nil, {}, binding.merge(method: nil), binding.merge(first_line: '3'), binding.merge(body_sha256: 'not-a-digest')].each do |scope|
      expect(client.method_body_at(**arguments, method_body: scope)).to include(success: false)
    end
    expect(client.method_body_at(**arguments, path: 'outside.rb')).to eq(success: false, reason: :outside_scope)
    expect(client.method_body_at(**arguments, sources: { '../outside.rb' => source })).to eq(success: false, reason: :invalid_sources)
  end

  it 'rejects duplicate bare method identities even when the supplied span matches one' do
    text = "#{source}\nmodule Another\n  def describe\n    :duplicate\n  end\nend\n"
    expect(client.method_body_at(**arguments, sources: sources.merge(path => text), source_sha256: checksum(text)))
      .to eq(success: false, reason: :no_unique_method)
  end

  it 'holds empty, endless and incomplete-body-range methods without broadening eligibility' do
    ["def describe\nend\n", "def describe = :value\n", "def describe\n  <<~TEXT\n    data\n  TEXT\nend\n"].each do |text|
      scope = binding_for(text)
      expect(client.method_body_at(sources: { path => text }, path: path, source_sha256: checksum(text), method_body: scope))
        .to include(success: false)
    end
  end

  it 'does not widen the existing single-statement editor' do
    selected = client.statement_at(sources: sources, path: path, line: 4)
    result = client.edit_statement(sources: sources, region: selected.fetch(:region), statement_id: selected.fetch(:statement).fetch(:id),
                                   operation: 'replace', code: replacement)
    expect(result).to eq(success: false, reason: :invalid_statement)
  end
end
