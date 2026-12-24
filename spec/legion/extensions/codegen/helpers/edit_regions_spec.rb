# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Client, '#edit_regions' do
  subject(:client) { described_class.new }

  let(:path) { 'spec/feature_spec.rb' }
  let(:edit) { { path: path, before: '    prepare', after: '    revised' } }
  let(:blocks) do
    %w[one two three].map { |name| "  before do\r\n    prepare\r\n    mode(:#{name})\r\n  end" }
  end
  let(:source) { "RSpec.describe 'résumé' do\r\n#{blocks.join("\r\n")}\r\nend\r\n" }
  let(:inputs) { { sources: { path => source }, edits: [edit] } }

  def choices(text:, before:, limit: 3)
    client.edit_regions(sources: { path => text }, edits: [edit.merge(before: before)], limit: limit)
  end

  it 'preserves indentation, multibyte text and internal line endings in source order' do
    expect(client.apply_proposal(**inputs)).to eq(success: false, reason: :ambiguous_edit)
    result = client.edit_regions(**inputs, limit: 3)
    expect(result).to eq(success: true, reason: :ambiguous_edit, match_count: 3, regions: [
                           { id: 'region_1', path: path, first_line: 2, last_line: 5, match_line: 3, before: blocks.first },
                           { id: 'region_2', path: path, first_line: 6, last_line: 9, match_line: 7, before: blocks[1] },
                           { id: 'region_3', path: path, first_line: 10, last_line: 13, match_line: 11, before: blocks.last }
                         ])
    expect(client.edit_regions(**inputs, limit: 4)).to eq(result)
    expect(client.apply_proposal(**inputs)).to eq(success: false, reason: :ambiguous_edit)
  end

  it 'requires a separate exact replacement and rejects a stale selection' do
    chosen = client.edit_regions(**inputs, limit: 3).fetch(:regions).fetch(1)
    next_edit = chosen.slice(:path, :before).merge(after: chosen.fetch(:before).sub('prepare', 'retry_prepare'))
    updated = client.apply_proposal(sources: inputs[:sources], edits: [next_edit])
    expect(updated.fetch(:sources).fetch(path)).to eq(source.sub(blocks[1], next_edit[:after]))
    expect(client.apply_proposal(sources: updated[:sources], edits: [next_edit])).to eq(success: false, reason: :unmatched_edit)
    expect(source).not_to include('retry_prepare')
  end

  it 'expands identical inner blocks only as far as distinct enclosing contexts' do
    contexts = %w[first second].map { |name| "context '#{name}' do\n  before { prepare }\nend" }
    report = choices(text: contexts.join("\n"), before: 'prepare')
    expect(report.fetch(:regions).map { |row| row[:before] }).to eq(contexts)
  end

  it 'never evaluates method bodies and stays within the selected source' do
    text = "def first\n  raise 'inert'\nend\ndef second\n  raise 'inert'\nend\n"
    result = client.edit_regions(sources: { path => text, 'lib/other.rb' => text },
                                 edits: [edit.merge(before: "raise 'inert'")], limit: 2)
    expect(result.fetch(:regions).map { |row| row.values_at(:path, :match_line) }).to eq([[path, 2], [path, 5]])
  end

  it 'counts all occurrences without returning partial, overlapping or out-of-scope excerpts' do
    expect(client.edit_regions(**inputs, limit: 2)).to eq(success: false, reason: :too_many_matches, match_count: 3)
    expect(choices(text: "before { 'aaaa' }", before: 'aa')).to eq(success: false, reason: :overlapping_edits, match_count: 3)
    expect(choices(text: "before do\n  prepare\n  prepare\nend", before: 'prepare')).to eq(success: false, reason: :overlapping_edits, match_count: 2)
    expect(choices(text: "prepare\nprepare", before: 'prepare')).to eq(success: false, reason: :no_unique_region, match_count: 2)
    expect(client.edit_regions(**inputs, edits: [edit.merge(path: 'other.rb')], limit: 3)).to eq(success: false, reason: :outside_scope)
  end

  it 'never approximates a missing match or applies a unique edit' do
    expect(choices(text: source, before: '    Prepare')).to eq(success: false, reason: :unmatched_edit, match_count: 0)
    expect(choices(text: source, before: 'mode(:one)')).to eq(success: false, reason: :unambiguous_edit, match_count: 1)
    expect(choices(text: "#{source}\ndef incomplete(", before: edit[:before])).to eq(success: false, reason: :invalid_syntax)
    expect(client.edit_regions(**inputs, edits: [edit, edit], limit: 3)).to eq(success: false, reason: :multiple_edits)
    [nil, 0, -1, 2.0, '2'].each do |limit|
      expect(client.edit_regions(**inputs, limit: limit)).to eq(success: false, reason: :invalid_limit)
    end
  end
end
