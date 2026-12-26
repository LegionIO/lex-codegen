# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Client, '#member_edits' do
  subject(:client) { described_class.new }

  let(:path) { 'lib/report.rb' }
  let(:statement) { 'écran.emit(format("東京", value), note: "écran.emit")' }
  let(:source) do
    ['# résumé', 'def show(écran, value)', "\técran.emit(value)", "\tif value", "\t\t#{statement}", "\tend", 'end'].join("\r\n").freeze
  end
  let(:sources) { { path => source, 'lib/other.rb' => "raise 'never run'\n#{statement}" }.freeze }
  let(:options) { { sources: sources, path: path, line: 5, names: %w[show! emit ready?] } }

  def lookup(text:, names: %w[emit show!], **)
    client.member_edits(sources: { path => text }, path: path, line: 1, names: names)
  end

  it 'changes only the member bytes of a complete nested call in the named file' do
    result = client.member_edits(**options)
    expect(result.fetch(:statement)).to eq(id: 'statement_1', line: 5, text: statement)
    expect(result.fetch(:choices).keys).to eq(%w[show! ready?])

    result[:choices].each do |name, edit|
      replacement = statement.sub('.emit(', ".#{name}(")
      expect(edit).to eq(path: path, before: statement, after: replacement)
      applied = client.apply_proposal(sources: sources, edits: [edit])
      expect(applied).to eq(success: true, sources: sources.merge(path => source.sub(statement, replacement)))
    end
  end

  it 'leaves ordinary block selection unchanged and does not apply or authorize the choice' do
    original = client.statement_at(sources: sources, path: path, line: 5)
    expect(original).to eq(success: false, reason: :no_unique_statement)
    selection = client.member_edits(**options)
    expect(selection.fetch(:success)).to be(true)
    expect(client.statement_at(sources: sources, path: path, line: 5)).to eq(original)
    expect(sources.fetch(path).lines.fetch(4)).to eq("\t\t#{statement}\r\n")
  end

  it 'accepts a simple receiver with a bare call, separate arguments or a predicate' do
    ['sink.emit', 'sink.emit value', 'sink.emit(value)', 'sink.emit(value, flag: true)'].each do |text|
      expect(lookup(text: text).dig(:choices, 'show!', :after)).to eq(text.sub('.emit', '.show!'))
    end
    expect(lookup(text: 'sink.ready?(value)', names: %w[ready? read]).dig(:choices, 'read', :after)).to eq('sink.read(value)')
  end

  it 'holds a repeated complete statement, including another literal occurrence' do
    ["sink.emit(value)\nsink.emit(value)", "sink.emit(value)\n# sink.emit(value)"].each do |text|
      expect(lookup(text: text)).to eq(success: false, reason: :ambiguous_edit)
    end
  end

  it 'requires a valid source map, approved path, one-based line and parseable source' do
    expect(client.member_edits(**options, sources: { path => "bad\xFF" })).to eq(success: false, reason: :invalid_sources)
    expect(client.member_edits(**options, path: 'other.rb')).to eq(success: false, reason: :outside_scope)
    [0, -1, '5', 5.0, nil].each do |line|
      expect(client.member_edits(**options, line: line)).to eq(success: false, reason: :invalid_line)
    end
    expect(client.member_edits(**options, line: 80)).to eq(success: false, reason: :invalid_location)
    expect(lookup(text: "sink.emit(value)\ndef broken(")).to eq(success: false, reason: :invalid_syntax)
  end

  it 'rejects partial inventories, malformed names and names that contain code' do
    [nil, 'emit', [], %w[emit], %w[emit emit], ['emit', :show], ['emit', nil], ['emit', '']].each do |names|
      expect(client.member_edits(**options, names: names)).to eq(success: false, reason: :invalid_member)
    end
    ['Show', 'résumé', 'send(value)', 'sink.run', 'run=', 'run!!', 'run; other', "run\n", "show\xFF"].each do |name|
      expect(client.member_edits(**options, names: ['emit', name])).to eq(success: false, reason: :invalid_member)
    end
    expect(client.member_edits(**options, names: %w[read write])).to eq(success: false, reason: :invalid_location)
  end

  it 'refuses partial calls, additional statements, indirect receivers, blocks and multiline arguments' do
    invalid = ['emit(value)', 'sink&.emit(value)', 'outer.sink.emit(value)', 'self.emit(value)', 'sink.()',
               'x = sink.emit(value)', 'sink.emit(value) if ready', 'sink.emit(value) # comment', 'sink.emit(value); extra',
               'sink.emit(value) { extra }', 'sink.emit(value, &callback)', "sink.emit(\nvalue\n)", "sink.emit(<<~DATA)\nx\nDATA\n"]
    invalid.each do |text|
      expect(lookup(text: text)).to eq(success: false, reason: :invalid_location)
    end
  end

  it 'does not let an ordinary replacement consume an adjacent argument' do
    expect(lookup(text: 'sink.emit!value', names: %w[emit! show])).to eq(success: false, reason: :invalid_location)
  end
end
