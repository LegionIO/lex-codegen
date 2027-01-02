# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Helpers::TierClassifier do
  describe '.classify' do
    it 'returns :simple for low occurrence count' do
      gap = { occurrence_count: 5 }
      expect(described_class.classify(gap: gap)).to eq(:simple)
    end

    it 'returns :simple at the threshold boundary' do
      gap = { occurrence_count: 10 }
      expect(described_class.classify(gap: gap)).to eq(:simple)
    end

    it 'returns :complex for high occurrence count' do
      gap = { occurrence_count: 11 }
      expect(described_class.classify(gap: gap)).to eq(:complex)
    end

    it 'returns :simple when count is nil' do
      gap = {}
      expect(described_class.classify(gap: gap)).to eq(:simple)
    end

    it 'reads thresholds from Settings when available' do
      allow(Legion::Settings).to receive(:dig).and_return(nil)
      allow(Legion::Settings).to receive(:dig).with(:codegen, :self_generate, :tier, :simple_max_occurrences).and_return(3)
      gap = { occurrence_count: 4 }
      expect(described_class.classify(gap: gap)).to eq(:complex)
    end

    it 'uses the canonical defaults without a legacy overlay' do
      allow(Legion::Settings).to receive(:dig).and_return(nil)
      gap = { occurrence_count: 10 }
      expect(described_class.classify(gap: gap)).to eq(:simple)
    end

    it 'uses explicit native extension settings ahead of the legacy default' do
      allow(described_class).to receive(:settings).and_return(generation: { simple_max_occurrences: 0 })
      expect(described_class.classify(gap: { occurrence_count: 1 })).to eq(:complex)
    end

    it 'retains canonical values for a standalone partial settings section' do
      allow(described_class).to receive(:settings).and_return(generation: { enabled: false })
      expect(described_class.classify(gap: { occurrence_count: 11 })).to eq(:complex)
    end
  end
end
