# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Client, '#apply_proposal' do
  subject(:client) { described_class.new }

  let(:path) { 'spec/feature_spec.rb' }
  let(:first) { { path: path, before: 'item.new', after: 'item.allocate' } }
  let(:second) { { path: path, before: 'object.new', after: 'object.allocate' } }
  let(:sources) { { path => "# résumé\nitem.new\nobject.new\n", 'lib/unchanged.rb' => +"true\n" }.freeze }

  it 'applies independent original snippets to a new map in either order' do
    expected = { path => "# résumé\nitem.allocate\nobject.allocate\n", 'lib/unchanged.rb' => "true\n" }
    [[first, second], [second, first]].each do |edits|
      expect(client.apply_proposal(sources: sources, edits: edits)).to eq(success: true, sources: expected)
    end
    expect(sources.fetch(path)).to include('item.new', 'object.new')
    expect(sources.fetch('lib/unchanged.rb')).not_to be_frozen
  end

  it 'parses proposed text without running it' do
    inert = first.merge(after: "raise 'only data'")
    result = client.apply_proposal(sources: sources, edits: [inert])
    expect(result.fetch(:sources).fetch(path)).to include(inert[:after])
  end

  it 'rejects overlapping, duplicated, ambiguous or newly introduced anchors atomically' do
    invalid = [
      [first, first], [first, first.merge(before: 'item', after: 'entry')], [first, first.merge(before: 'new', after: 'allocate')],
      [first, first.merge(before: 'item.allocate', after: 'item.other')]
    ]
    invalid.each do |edits|
      result = client.apply_proposal(sources: sources, edits: edits)
      expect(result[:success]).to be(false)
      expect(result).not_to have_key(:sources)
    end
  end

  it 'requires in-scope, parseable Ruby and a substantive change' do
    invalid = [[], [first.merge(path: 'other.rb')], [first.merge(after: '(')], [first.merge(after: 'item.new # different comment')],
               [first.merge(before: '')], [first.merge(after: 'item.new')], [first.merge(command: 'unused')], [nil]]
    invalid.each do |edits|
      expect(client.apply_proposal(sources: sources, edits: edits)).to include(success: false)
    end
  end

  it 'does not accept aliases, non-Ruby names or invalid encodings as approved paths' do
    ['/example.rb', '../example.rb', 'lib/../example.rb', 'a.md', "\xFF"].each do |name|
      expect(client.apply_proposal(sources: { name => 'item.new' }, edits: [first.merge(path: name)])).to include(success: false)
    end
  end
end
