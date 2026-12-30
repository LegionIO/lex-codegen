# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'open3'
require 'rbconfig'
require 'digest/sha2'

# Unscored crossover: each child loads the checkout or one scoped control.
# Apollo evidence: lib/legion/apollo/local.rb:81-95 and
# spec/legion/apollo/local/ingest_spec.rb:195-196. No Apollo code or data is loaded.
RSpec.describe Legion::Extensions::Codegen::Runners::FromGap, 'public singleton alias evidence controls' do
  let(:context_path) { 'lib/legion/extensions/codegen/helpers/sibling_context.rb' }
  let(:validation_path) { 'lib/legion/extensions/codegen/helpers/sibling_validation.rb' }
  let(:editor) { Legion::Extensions::Codegen::Client.new }
  let(:source) { [context_path, validation_path].to_h { |path| [path, File.binread(path)] } }

  let(:sibling) do
    <<~RUBY
      module Local
        class << self
          def write_entry(content:, tags: [])
            { success: true, content: content, tags: tags }
          end
          alias upsert write_entry
        end
      end
    RUBY
  end
  let(:caller_source) do
    <<~RUBY
      module Client
        def self.write(content:)
          Local.upsert(content: content, tags: [])
        end
      end
    RUBY
  end
  let(:gap) do
    { id: 'public-alias-evidence', type: :existing_file,
      intent: 'Preserve the public sibling API and reject undefined sibling calls.',
      repro: 'The caller already uses a public singleton alias for the explicitly defined sibling method.',
      target_sources: [{ path: 'lib/client.rb', source: caller_source }, { path: 'lib/local.rb', source: sibling }],
      target_paths: ['lib/client.rb'] }
  end
  let(:a_control) do
    control(sources: source, path: context_path, fragment: 'source.to_s.lines.grep(/^ *def [A-Za-z_]/)',
            replacement: 'source.to_s.lines.grep(/^ *(?:def [A-Za-z_]|alias +[a-z_]\w*[?!]? +[a-z_]\w*[?!]?\b)/)')
  end
  let(:b_control) do
    control(sources: source, path: validation_path, fragment: 'names.uniq',
            replacement: 'names.concat(text.scan(/^ *alias +([a-z_]\w*[?!]?) +([a-z_]\w*[?!]?)/)' \
                         '.filter_map { |name, original| name if names.include?(original) }).uniq')
  end
  let(:both_controls) { a_control.merge(validation_path => b_control.fetch(validation_path)) }

  around do |example|
    Dir.mktmpdir('codegen-alias-control-') do |directory|
      @root = File.realpath(directory)
      example.run
    end
  end

  def control(sources:, path:, fragment:, replacement:)
    lines = sources.fetch(path).lines
    matches = lines.each_index.select { |index| lines[index].include?(fragment) }
    expect(matches.size).to eq(1)
    point = editor.statement_at(sources: sources, path: path, line: matches.first + 1)
    expect(point).to include(success: true)
    code = point.fetch(:statement).fetch(:text).sub(fragment) { replacement }
    edited = editor.edit_statement(sources: sources, region: point.fetch(:region), statement_id: point.fetch(:statement).fetch(:id),
                                   operation: 'replace', code: code)
    expect(edited).to include(success: true)
    applied = editor.apply_proposal(sources: sources, edits: [edited.fetch(:edit)])
    expect(applied).to include(success: true)
    applied.fetch(:sources)
  end

  def native_call(implementation:, reply:)
    selected = Dir.mktmpdir('selected-', @root)
    implementation.each do |path, bytes|
      destination = File.join(selected, path)
      FileUtils.mkdir_p(File.dirname(destination))
      File.binwrite(destination, bytes)
    end
    payload = { source_root: selected, output_dir: File.join(selected, 'output'), gap: gap, reply: reply }
    environment = ENV.slice('PATH', 'GEM_HOME', 'GEM_PATH', 'BUNDLE_GEMFILE', 'BUNDLE_PATH', 'BUNDLE_WITHOUT', 'LANG')
                     .merge('HOME' => @root, 'LEGION_DNS_BOOTSTRAP' => 'false')
    script = File.expand_path('../../../../support/accessor_causality_child.rb', __dir__)
    stdout, stderr, status = Open3.capture3(environment, RbConfig.ruby, '-Ilib', script,
                                            stdin_data: Legion::JSON.dump(payload), unsetenv_others: true, close_others: true)
    expect(status.success?).to be(true), "#{stdout}\n#{stderr}"
    result = Legion::JSON.load(stdout.lines.last)
    expect(result[:sources]).to eq(implementation.to_h do |path, bytes|
      [path.to_sym, { path: File.join(selected, path), sha256: Digest::SHA256.hexdigest(bytes) }]
    end)
    expect(result[:pid]).not_to eq(Process.pid)
    expect(result[:requests].size).to eq(1)
    expect(result[:requests].first.dig(:caller, :operation)).to eq('generate_existing_file')
    result
  end

  it 'freezes an actual public singleton alias relationship, not an invented caller API' do
    path = File.join(@root, 'owner.rb')
    File.binwrite(path, sibling)
    namespace = Module.new
    load(path, namespace)
    owner = namespace.const_get(:Local, false)
    expect(owner.public_methods(false)).to include(:upsert, :write_entry)
    expect(owner.method(:upsert)).to eq(owner.method(:write_entry))
    expect(owner.upsert(content: 'fixture')).to eq(owner.write_entry(content: 'fixture'))
  end

  it 'exposes the alias relationship downstream only during the real A intervention and removes it on restoration' do
    observations = [source, a_control, source].map { |implementation| native_call(implementation: implementation, reply: '') }
    expect(observations.map { |entry| entry[:pid] }.uniq.size).to eq(3)
    prompts = observations.map do |entry|
      expect(entry[:result]).to include(success: false, reason: 'llm_empty_response')
      entry[:requests].first.fetch(:message)
    end
    expect(prompts.last).to eq(prompts.first)
    expect(prompts.first).not_to include('alias upsert write_entry')
    expect(prompts[1].scan('alias upsert write_entry').size).to eq(1)
    prompts.each do |prompt|
      expect(prompt).to include(caller_source, 'Local.upsert(content: content, tags: [])',
                                'def write_entry(content:, tags: [])', 'Sibling file: lib/local.rb', gap[:intent], gap[:repro])
      expect(prompt).not_to include('{ success: true, content: content, tags: tags }')
    end
  end

  it 'separates the B mismatch from A and accepts the real alias only while the scoped B control is loaded' do
    implementations = [source, a_control, b_control, both_controls, source]
    observations = implementations.map { |implementation| native_call(implementation: implementation, reply: caller_source) }
    expect(observations.map { |entry| entry[:pid] }.uniq.size).to eq(5)
    [0, 1, 4].each do |index|
      expect(observations[index][:result]).to include(success: false, reason: 'cross_file_api_mismatch', missing_methods: ['upsert'])
    end
    [2, 3].each do |index|
      result = observations[index].fetch(:result)
      expect(result).to include(success: true, code: caller_source, target_path: 'lib/client.rb')
      expect(File.binread(result.fetch(:file_path))).to eq(caller_source)
    end
    prompts = observations.map { |entry| entry[:requests].first.fetch(:message) }
    expect(prompts[2]).to eq(prompts[0])
    expect(prompts[3]).to eq(prompts[1])
    expect(prompts[4]).to eq(prompts[0])
  end

  it 'retains the explicit method, undefined-call rejection and Ruby syntax checks independently of either intervention' do
    [source, a_control, b_control, both_controls].each do |implementation|
      explicit = caller_source.sub('Local.upsert', 'Local.write_entry')
      accepted = native_call(implementation: implementation, reply: explicit).fetch(:result)
      expect(accepted).to include(success: true, code: explicit)
      expect(File.binread(accepted.fetch(:file_path))).to eq(explicit)
      rejected = native_call(implementation: implementation, reply: explicit.sub('Local.write_entry', 'Local.invented_api'))
      expect(rejected[:result]).to include(success: false, reason: 'cross_file_api_mismatch', missing_methods: ['invented_api'])
      invalid = native_call(implementation: implementation, reply: "#{explicit}\ndef broken(\n")
      expect(invalid[:result]).to include(success: false, reason: 'invalid_ruby')
    end
  end
end
