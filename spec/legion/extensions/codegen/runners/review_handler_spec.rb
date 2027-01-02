# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Runners::ReviewHandler do
  before { Legion::Extensions::Codegen::Helpers::GeneratedRegistry.reset! }

  let(:generation) do
    {
      id: 'gen_001', gap_id: 'gap_abc', gap_type: 'unmatched_intent',
      tier: 'simple', name: 'Greeter', file_path: '/tmp/gen.rb',
      spec_path: '/tmp/gen_spec.rb', confidence: 0.95
    }
  end

  before do
    Legion::Extensions::Codegen::Helpers::GeneratedRegistry.persist(generation: generation)
  end

  describe '.handle_verdict' do
    it 'propagates programming errors from the registry on explicit standalone calls' do
      allow(Legion::Extensions::Codegen::Helpers::GeneratedRegistry).to receive(:get).and_raise(NoMethodError, 'invalid registry implementation')
      expect { described_class.handle_verdict(review: { generation_id: 'gen_001', verdict: :approve }) }.to raise_error(NoMethodError)
    end

    it 'retains standalone retry defaults with a partial section and honors an explicit zero limit' do
      allow(described_class).to receive(:settings).and_return(review: { enabled: false })
      expect(described_class.handle_verdict(review: { generation_id: 'gen_001', verdict: :revise })).to include(action: :retry_queued)
      allow(described_class).to receive(:settings).and_return(review: { enabled: false, max_retries: 0 })
      expect(described_class.handle_verdict(review: { generation_id: 'gen_001', verdict: :revise })).to include(action: :parked)
    end

    it 'holds an ambiguous historical decoded approval without activating its path' do
      review = { generation_id: 'gen_001', verdict: :approve, confidence: 0.9, issues: ['note'], scores: { clarity: 0.8 } }
      expect(described_class).not_to receive(:approve)
      result = described_class.handle_verdict(**review, verdict: 'approve', task_id: 42)
      expect(result).to include(success: false, reason: :unknown_identity, activated: false)
    end

    it 'keeps an explicit review separate from decoded fields' do
      result = described_class.handle_verdict(review: { generation_id: 'gen_001', verdict: :reject },
                                              generation_id: 'missing', verdict: 'approve')
      expect(result).to include(success: true, action: :parked, generation_id: 'gen_001')
    end

    it 'does not fabricate a record when a decoded event has an unknown generation' do
      result = described_class.handle_verdict(review: nil, generation_id: 'missing', verdict: 'approve')
      expect(result).to include(success: false, reason: :not_found, generation_id: 'missing')
      expect(Legion::Extensions::Codegen::Helpers::GeneratedRegistry.get(id: 'gen_001')[:status]).to eq('pending')
    end

    it 'approves when verdict is :approve' do
      review = { generation_id: 'gen_001', verdict: :approve, confidence: 0.95 }
      result = described_class.handle_verdict(review: review)
      expect(result[:success]).to be true
      expect(result[:action]).to eq(:approved)
    end

    it 'updates registry status to approved' do
      review = { generation_id: 'gen_001', verdict: :approve, confidence: 0.95 }
      described_class.handle_verdict(review: review)
      record = Legion::Extensions::Codegen::Helpers::GeneratedRegistry.get(id: 'gen_001')
      expect(record[:status]).to eq('approved')
    end

    it 'parks when verdict is :reject' do
      review = { generation_id: 'gen_001', verdict: :reject, confidence: 0.1, issues: ['dangerous'] }
      result = described_class.handle_verdict(review: review)
      expect(result[:success]).to be true
      expect(result[:action]).to eq(:parked)
    end

    it 'retries when verdict is :revise and under max_retries' do
      review = { generation_id: 'gen_001', verdict: :revise, confidence: 0.4, issues: ['needs work'] }
      result = described_class.handle_verdict(review: review)
      expect(result[:success]).to be true
      expect(result[:action]).to eq(:retry_queued)
    end

    it 'parks when verdict is :revise but at max_retries' do
      # Set attempt_count to max
      Legion::Extensions::Codegen::Helpers::GeneratedRegistry.reset!
      gen = generation.merge(attempt_count: 2)
      Legion::Extensions::Codegen::Helpers::GeneratedRegistry.persist(generation: gen)

      review = { generation_id: 'gen_001', verdict: :revise, confidence: 0.4 }
      allow(Legion::Settings).to receive(:dig).and_return(nil)
      allow(Legion::Settings).to receive(:dig).with(:codegen, :self_generate, :validation, :max_retries).and_return(2)
      result = described_class.handle_verdict(review: review)
      expect(result[:action]).to eq(:parked)
    end

    it 'returns failure for unknown generation_id' do
      review = { generation_id: 'missing', verdict: :approve }
      result = described_class.handle_verdict(review: review)
      expect(result[:success]).to be false
    end
  end
end
