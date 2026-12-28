# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

# Permanent native consumer regressions for FromGap existing-file generation.
# Deterministic adapter responses are unscored assistance, not earned wins.
RSpec.describe Legion::Extensions::Codegen::Runners::FromGap, 'existing-file retry consumer' do
  subject(:runner) { Object.new.extend(described_class) }

  let(:requests) { [] }
  let(:candidate) { target_source }
  let(:target_source) do
    <<~RUBY
      # frozen_string_literal: true
      module RepairExample
        module Worker
          def self.call
            Catalog.label
          end
        end
      end
    RUBY
  end
  let(:sibling_source) do
    <<~RUBY
      # frozen_string_literal: true
      module RepairExample
        class Catalog
          class << self
            attr_accessor :label, :count
            def fetch = label
          end
        end
      end
    RUBY
  end
  let(:gap) do
    {
      id: 'native-retry-consumer', type: :existing_file,
      intent: 'Use the catalog label without changing the worker interface.',
      repro: 'The worker must use the public catalog API.',
      target_sources: [
        { path: 'lib/repair_example/worker.rb', source: target_source },
        { path: 'lib/repair_example/catalog.rb', source: sibling_source }
      ]
    }
  end

  before do
    captured = requests
    response = candidate
    stub_const('Legion::LLM', Module.new)
    stub_const('Legion::LLM::VERSION', '0.16.61')
    stub_const('Legion::LLM::LLMError', Class.new(StandardError))
    # Deterministic adapter assistance only: no provider call or scored repair.
    stub_const('Legion::LLM::Helper', Module.new do
      define_method(:llm_connected?) { true }
      define_method(:llm_chat) do |**arguments|
        captured << arguments
        { message: { content: response } }
      end
    end)
  end

  around do |example|
    Dir.mktmpdir('codegen-retry-consumer') do |directory|
      runner.define_singleton_method(:output_dir) { directory }
      example.run
    end
  end

  describe 'native attr_accessor sibling API extraction' do
    it 'recognizes attr_accessor names as valid sibling API and completes generation' do
      result = runner.generate(gap: gap)

      expect(result).to include(success: true, target_path: gap[:target_sources].first[:path])
      expect(requests.size).to eq(1)

      prompt = requests.first.fetch(:message)
      expect(prompt).to include('Sibling file: lib/repair_example/catalog.rb')
      expect(prompt).to include('def fetch')
    end

    it 'rejects a proposal calling an accessor the sibling does not define' do
      bad_code = target_source.sub('Catalog.label', 'Catalog.title')
      self.candidate = bad_code

      result = runner.generate(gap: gap)

      expect(result).to include(success: false, reason: :cross_file_api_mismatch)
      expect(result[:missing_methods]).to include('title')
    end

    it 'accepts a proposal calling an accessor the sibling defines via attr_accessor' do
      good_code = target_source.sub('Catalog.label', "Catalog.label\n            Catalog.count")
      self.candidate = good_code

      result = runner.generate(gap: gap)

      expect(result).to include(success: true)
    end
  end

  describe 'repair_feedback consumer' do
    let(:prior_failures) do
      [
        { attempt: 1, status: 'failed', reason: 'cross_file_api_mismatch',
          error: 'Proposal called Catalog.title which is not defined', missing_methods: %w[title] },
        { attempt: 2, status: 'failed', reason: 'invalid_ruby',
          error: 'unexpected end-of-input' }
      ]
    end

    it 'includes bounded prior failure diagnostics in the prompt when repair_feedback is present' do
      feedback_gap = gap.merge(repair_feedback: prior_failures)

      result = runner.generate(gap: feedback_gap)

      expect(result).to include(success: true)
      expect(requests.size).to eq(1)

      prompt = requests.first.fetch(:message)
      expect(prompt).to include('Previous repair attempts failed')
      expect(prompt).to include('cross_file_api_mismatch')
      expect(prompt).to include('Catalog.title which is not defined')
      expect(prompt).to include('invalid_ruby')
      expect(prompt).to include('unexpected end-of-input')
    end

    it 'omits the feedback section when repair_feedback is absent' do
      result = runner.generate(gap: gap)

      expect(result).to include(success: true)
      prompt = requests.first.fetch(:message)
      expect(prompt).not_to include('Previous repair attempts failed')
    end

    it 'omits the feedback section when repair_feedback is empty' do
      result = runner.generate(gap: gap.merge(repair_feedback: []))

      expect(result).to include(success: true)
      prompt = requests.first.fetch(:message)
      expect(prompt).not_to include('Previous repair attempts failed')
    end

    it 'bounds error text to 4096 UTF-8 bytes' do
      oversized_error = 'x' * 5000
      feedback = [{ attempt: 1, status: 'failed', reason: 'invalid_ruby', error: oversized_error }]
      feedback_gap = gap.merge(repair_feedback: feedback)

      runner.generate(gap: feedback_gap)

      prompt = requests.first.fetch(:message)
      # The projected error must be present but truncated
      expect(prompt).to include('invalid_ruby')
      expect(prompt.bytesize).to be < (target_source.bytesize + sibling_source.bytesize + 7000)
    end

    it 'bounds reason to 128 UTF-8 bytes' do
      oversized_reason = 'r' * 200
      feedback = [{ attempt: 1, status: 'failed', reason: oversized_reason }]
      feedback_gap = gap.merge(repair_feedback: feedback)

      runner.generate(gap: feedback_gap)

      prompt = requests.first.fetch(:message)
      expect(prompt).not_to include(oversized_reason)
    end

    it 'includes missing_methods when present and within bounds' do
      feedback = [{ attempt: 1, status: 'failed', reason: 'cross_file_api_mismatch',
                    missing_methods: %w[title author] }]
      feedback_gap = gap.merge(repair_feedback: feedback)

      runner.generate(gap: feedback_gap)

      prompt = requests.first.fetch(:message)
      expect(prompt).to include('title')
      expect(prompt).to include('author')
    end

    it 'skips oversized method names instead of truncating them' do
      oversized_name = 'm' * 200
      feedback = [{ attempt: 1, status: 'failed', reason: 'cross_file_api_mismatch',
                    missing_methods: [oversized_name, 'valid_name'] }]
      feedback_gap = gap.merge(repair_feedback: feedback)

      runner.generate(gap: feedback_gap)

      prompt = requests.first.fetch(:message)
      expect(prompt).not_to include(oversized_name)
      expect(prompt).to include('valid_name')
    end

    it 'preserves intent, repro, and target_sources unchanged when feedback is present' do
      feedback_gap = gap.merge(repair_feedback: prior_failures)

      runner.generate(gap: feedback_gap)

      prompt = requests.first.fetch(:message)
      expect(prompt).to include(gap[:intent])
      expect(prompt).to include(gap[:repro])
      expect(prompt).to include('Target file: lib/repair_example/worker.rb')
      expect(prompt).to include(target_source)
    end

    it 'limits projection to the last 3 entries' do
      four_failures = (1..4).map { |i| { attempt: i, status: 'failed', reason: "fail_#{i}" } }
      feedback_gap = gap.merge(repair_feedback: four_failures)

      runner.generate(gap: feedback_gap)

      prompt = requests.first.fetch(:message)
      expect(prompt).not_to include('fail_1')
      expect(prompt).to include('fail_2')
      expect(prompt).to include('fail_3')
      expect(prompt).to include('fail_4')
    end
  end

  private

  def candidate=(value)
    @candidate_override = value
    # Rebind the adapter to return the new candidate
    captured = requests
    response = value
    runner.define_singleton_method(:llm_chat) do |**arguments|
      captured << arguments
      { message: { content: response } }
    end
  end
end
