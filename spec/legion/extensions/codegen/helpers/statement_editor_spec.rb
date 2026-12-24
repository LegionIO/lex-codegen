# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Client, 'statement selection' do
  subject(:client) { described_class.new }

  let(:path) { 'spec/scoped_spec.rb' }
  let(:source) do
    [
      "context 'résumé' do",
      "\tbefore do",
      "\t\tprepare",
      "\t\t# preserve this line",
      "\t\tvalue(",
      "\t\t  '東京'",
      "\t\t)",
      "\t\tprobe",
      "\tend",
      "\tbefore do",
      "\t\tprepare",
      "\t\tother",
      "\tend",
      'end'
    ].join("\r\n").freeze
  end
  let(:sources) { { path => source, 'spec/other_spec.rb' => "raise 'never executed'" }.freeze }
  let(:regions) do
    edits = [{ path: path, before: 'prepare', after: 'updated' }]
    client.edit_regions(sources: sources, edits: edits, limit: 2).fetch(:regions)
  end
  let(:region) { regions.first }
  let(:options) { { sources: sources, region: region, statement_id: 'statement_1', operation: 'replace', code: 'revised' } }

  def expand(**overrides)
    result = client.edit_statement(**options, **overrides)
    edit = result.fetch(:edit)
    expect(edit.slice(:path, :before)).to eq(region.slice(:path, :before))
    client.apply_proposal(sources: sources, edits: [edit]).fetch(:sources)
  end

  it 'offers only whole direct single-line statements and never a partial set' do
    expect(client.statement_regions(sources: sources, region: region, limit: 2)).to eq(
      success: true, statements: [{ id: 'statement_1', line: 3, text: 'prepare' }, { id: 'statement_2', line: 8, text: 'probe' }]
    )
    expect(client.statement_regions(sources: sources, region: region, limit: 1)).to eq(success: false, reason: :too_many_statements)
    expect(client.statement_regions(sources: sources, region: region, limit: 0)).to eq(success: false, reason: :invalid_limit)
  end

  it 'replaces one selected statement and leaves all other bytes intact' do
    result = expand(code: "record('résumé; 東京')")
    expect(result).to eq(sources.merge(path => source.sub('prepare', "record('résumé; 東京')")))
    expect(result.fetch(path).scan('prepare').size).to eq(1)
    expect(client.edit_statement(**options, sources: result)).to eq(success: false, reason: :invalid_region)
  end

  it 'inserts after a chosen statement with the same tabs and line endings' do
    inserted = expand(statement_id: 'statement_2', operation: 'insert_after', code: "raise 'data only'")
    expect(inserted).to eq(sources.merge(path => source.sub('probe', "probe\r\n\t\traise 'data only'")))
  end

  it 'handles ordinary methods independently from block syntax' do
    text = "def first\n  adjust\n  result\nend\ndef last\n  adjust\n  other\nend\n"
    input = { path => text }
    match = client.edit_regions(sources: input, edits: [{ path: path, before: 'adjust', after: 'step' }], limit: 2)
    target = match.fetch(:regions).last
    expect(client.statement_regions(sources: input, region: target, limit: 2).fetch(:statements).map { |item| item[:line] }).to eq([6, 7])
    result = client.edit_statement(**options, sources: input, region: target)
    expect(result.fetch(:edit).fetch(:after)).to eq("def last\n  revised\n  other\nend")
  end

  it 'rejects a stale or partial block, changed path, wrong span or duplicate text' do
    [region.merge(path: 'outside.rb'), region.merge(first_line: 1), region.merge(last_line: 8), region.merge(match_line: 99),
     region.merge(before: region[:before].lines.first.chomp), region.merge(before: 'prepare'), region.merge(extra: 'unknown')].each do |invalid|
      expect(client.statement_regions(sources: sources, region: invalid, limit: 3)).to include(success: false)
      expect(client.edit_statement(**options, region: invalid)).to include(success: false)
    end
    repeated = sources.merge(path => "#{source}\n#{region[:before]}")
    expect(client.edit_statement(**options, sources: repeated)).to include(success: false)
  end

  it 'rejects unsupported selections and incomplete or multiple statements' do
    [nil, '', '   ', '# comment', 'value # comment', 'before do', 'foo;', 'foo; bar', "foo\nbar", "foo\rbar", 'foo \\',
     'foo(', "foo\0", "foo\xFF", 'prepare', 'value = <<~DATA', 'run { first; second }'].each do |code|
      expect(client.edit_statement(**options, code: code)).to include(success: false)
    end
    expect(client.edit_statement(**options, statement_id: 'statement_3')).to include(success: false)
    expect(client.edit_statement(**options, operation: 'remove')).to include(success: false)
  end

  it 'rejects a single valid line that changes how an existing sibling is parsed' do
    expect(client.edit_statement(**options, code: 'probe = true')).to eq(success: false, reason: :changed_context)
  end
end
