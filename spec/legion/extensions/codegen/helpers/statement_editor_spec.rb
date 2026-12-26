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

  it 'targets a known line without requiring an ambiguous edit first' do
    result = client.statement_at(sources: sources, path: path, line: 8)
    expect(result).to eq(success: true, region: region.merge(match_line: 8), statement: { id: 'statement_2', line: 8, text: 'probe' })
    selected = client.edit_statement(sources: sources, region: result[:region], statement_id: result[:statement][:id],
                                     operation: 'replace', code: 'recorded')
    proposal = client.apply_proposal(sources: sources, edits: [selected.fetch(:edit)])
    expect(proposal.fetch(:sources)).to eq(sources.merge(path => source.sub('probe', 'recorded')))
  end

  it 'binds the exact approved path and unique scope even for repeated statement text' do
    second = client.statement_at(sources: sources, path: path, line: 11)
    expect(second.fetch(:statement)).to eq(id: 'statement_1', line: 11, text: 'prepare')
    expect(second.fetch(:region).fetch(:before)).to eq(regions.last[:before])
    duplicate = sources.merge(path => "#{source}\n#{region[:before]}")
    expect(client.statement_at(sources: duplicate, path: path, line: 3)).to eq(success: false, reason: :no_unique_region)
    expect(client.statement_at(sources: sources, path: 'not-approved.rb', line: 8)).to eq(success: false, reason: :outside_scope)
  end

  it 'withholds a choice for missing lines, delimiters, comments, partial calls or ambiguous statements' do
    [nil, false, 8.0, '8', -1, 0, 1, 2, 4, 5, 6, 7, 9, 999].each do |line|
      expect(client.statement_at(sources: sources, path: path, line: line)).to include(success: false)
    end
    compound = sources.merge(path => source.sub('probe', 'probe; second'))
    expect(client.statement_at(sources: compound, path: path, line: 8)).to eq(success: false, reason: :no_unique_statement)
    invalid = sources.merge(path => "#{source}\ndef broken(")
    expect(client.statement_at(sources: invalid, path: path, line: 8)).to eq(success: false, reason: :invalid_syntax)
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

  it 'selects and replaces exact statements in nested if and unless branches' do
    nested_path = 'spec/nested_spec.rb'
    nested = [
      'def process',
      '  if ready?',
      '    if retry?',
      '      retry_now',
      '    else',
      '      fallback',
      '    end',
      '  else',
      '    unless stopped?',
      '      continue',
      '    end',
      '  end',
      'end',
      ''
    ].join("\n")
    nested_sources = { nested_path => nested }.freeze

    retry_result = client.statement_at(sources: nested_sources, path: nested_path, line: 4, nested: true)
    continue_result = client.statement_at(sources: nested_sources, path: nested_path, line: 10, nested: true)
    expect(retry_result.fetch(:region).except(:match_line)).to eq(continue_result.fetch(:region).except(:match_line))
    expect(retry_result.fetch(:statement)).to include(line: 4, text: 'retry_now')
    expect(continue_result.fetch(:statement)).to include(line: 10, text: 'continue')

    retry_edit = client.edit_statement(
      sources: nested_sources, region: retry_result.fetch(:region), statement_id: retry_result.dig(:statement, :id),
      operation: 'replace', code: 'retry_later', nested: true
    )
    continue_edit = client.edit_statement(
      sources: nested_sources, region: continue_result.fetch(:region), statement_id: continue_result.dig(:statement, :id),
      operation: 'replace', code: 'continue_later', nested: true
    )
    expect(retry_edit).to include(success: true)
    expect(continue_edit).to include(success: true)
    expect(retry_edit.fetch(:edit).fetch(:before)).to eq(retry_result.fetch(:region).fetch(:before))
    expect(retry_edit.fetch(:edit).fetch(:after)).to include('retry_later').and include('fallback')
  end

  it 'preserves nested replacements when the region starts after line one' do
    nested_path = 'spec/offset_nested_spec.rb'
    nested = [
      '# frozen_string_literal: true',
      '# offset one',
      '# offset two',
      '# offset three',
      '# offset four',
      'def process',
      '  if ready?',
      '    retry_now',
      '  else',
      '    fallback',
      '  end',
      'end',
      ''
    ].join("\n")
    nested_sources = { nested_path => nested }.freeze
    selected = client.statement_at(sources: nested_sources, path: nested_path, line: 8, nested: true)

    expect(selected).to include(success: true)
    result = client.edit_statement(
      sources: nested_sources, region: selected.fetch(:region), statement_id: selected.dig(:statement, :id),
      operation: 'replace', code: 'retry_later', nested: true
    )

    expect(result).to include(success: true)
    expect(result.fetch(:edit).fetch(:after)).to include('retry_later').and include('fallback')
  end

  it 'rejects nested blocks, escaping grammar, stale lines and non-opt-in selections' do
    nested_path = 'spec/nested_spec.rb'
    nested = "def process\n  if ready?\n    retry_now\n  else\n    fallback\n  end\nend\n"
    nested_sources = { nested_path => nested }.freeze
    selected = client.statement_at(sources: nested_sources, path: nested_path, line: 3, nested: true)
    expect(selected).to include(success: true)
    options = {
      sources: nested_sources, region: selected.fetch(:region), statement_id: selected.dig(:statement, :id),
      operation: 'replace', nested: true
    }

    ['if other', 'retry_now; escape', 'run { nested }', "retry_now\nescape"].each do |code|
      expect(client.edit_statement(**options, code: code)).to include(success: false)
    end
    expect(client.edit_statement(**options, code: 'changed', operation: 'insert_after')).to eq(
      success: false, reason: :invalid_operation
    )
    stale = nested_sources.merge(nested_path => nested.sub('retry_now', 'retry_later'))
    expect(client.edit_statement(**options, sources: stale, code: 'changed')).to include(success: false)
    expect(client.statement_at(sources: nested_sources, path: nested_path, line: 3)).to include(success: false)
  end
end
