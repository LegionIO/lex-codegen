# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'open3'
require 'rbconfig'
require 'digest/sha2'

RSpec.describe Legion::Extensions::Codegen::Runners::FromGap, 'native accessor evidence controls' do
  let(:context_path) { 'lib/legion/extensions/codegen/helpers/sibling_context.rb' }
  let(:validation_path) { 'lib/legion/extensions/codegen/helpers/sibling_validation.rb' }
  let(:source) { [context_path, validation_path].to_h { |path| [path, File.binread(path)] } }
  let(:editor) { Legion::Extensions::Codegen::Client.new }
  let(:sibling) do
    <<~RUBY
      module Pool
        class << self
          attr_reader :lease_limit
          attr_writer :pending
          attr_accessor :generation
          def flush = true
        end
      end
    RUBY
  end
  let(:good_context) do
    control(sources: source, path: context_path, fragment: 'source.to_s.lines.grep(/^ *def [A-Za-z_]/)',
            replacement: 'source.to_s.lines.grep(/^ *(?:def [A-Za-z_]|(?:m|c)?attr_(?:reader|writer|accessor)\b)/)')
  end
  let(:good_validator) do
    control(sources: good_context, path: validation_path, fragment: '(?:read|write|accessor)s?', replacement: '(?:reader|writer|accessor)')
  end
  let(:gap) do
    { id: 'accessor-evidence-control', type: :existing_file,
      intent: 'Preserve real sibling APIs and reject invented calls while retaining explicit method definitions.',
      repro: 'The sibling API validator rejects an existing supported API. Preserve all unrelated behavior.',
      target_sources: [{ path: validation_path, source: source.fetch(validation_path) }, { path: 'lib/pool.rb', source: sibling }],
      target_paths: [validation_path] }
  end

  around do |example|
    Dir.mktmpdir('codegen-accessor-control-') do |directory|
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
    editor.apply_proposal(sources: sources, edits: [edited.fetch(:edit)]).fetch(:sources)
  end

  def native_call(implementation:, reply:, task: gap)
    selected = Dir.mktmpdir('selected-', @root)
    implementation.each do |path, bytes|
      destination = File.join(selected, path)
      FileUtils.mkdir_p(File.dirname(destination))
      File.binwrite(destination, bytes)
    end
    payload = { source_root: selected, output_dir: File.join(@root, 'output'), gap: task, reply: reply }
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
    result
  end

  it 'adds actual accessor declarations to the native B request only while the A intervention is loaded' do
    observations = [source, good_context, source].map { |implementation| native_call(implementation: implementation, reply: '') }
    expect(observations.map { |entry| entry[:pid] }.uniq.size).to eq(3)
    expect(observations.map { |entry| entry[:pid] }).not_to include(Process.pid)
    prompts = observations.map do |entry|
      expect(entry[:result]).to include(success: false, reason: 'llm_empty_response')
      expect(entry[:requests].size).to eq(1)
      entry[:requests].first.fetch(:message)
    end
    expect(prompts.last).to eq(prompts.first)
    declarations = ['attr_reader :lease_limit', 'attr_writer :pending', 'attr_accessor :generation']
    declarations.each do |declaration|
      expect(prompts.first).not_to include(declaration)
      expect(prompts[1].scan(declaration).size).to eq(1)
    end
    prompts.each do |prompt|
      expect(prompt).to include(source.fetch(validation_path), gap[:intent], gap[:repro], 'def flush = true', 'Sibling file: lib/pool.rb')
    end
  end

  it 'repairs the independent native accessor rejection without accepting an undefined sibling API' do
    task = gap.merge(target_sources: [{ path: 'lib/client.rb', source: "module Client\nend\n" }, gap[:target_sources].last],
                     target_paths:   ['lib/client.rb'])
    valid = "module Client\n  def self.read = Pool.lease_limit\nend\n"
    baseline = native_call(implementation: good_context, task: task, reply: valid)
    expect(baseline[:result]).to include(success: false, reason: 'cross_file_api_mismatch', missing_methods: ['lease_limit'])
    repaired = native_call(implementation: good_validator, task: task, reply: valid)
    expect(repaired[:result]).to include(success: true, code: valid)
    expect(File.binread(repaired[:result][:file_path])).to eq(valid)
    protected = native_call(implementation: good_validator, task: task, reply: valid.sub('lease_limit', 'invented_api'))
    expect(protected[:result]).to include(success: false, reason: 'cross_file_api_mismatch', missing_methods: ['invented_api'])
  end
end
