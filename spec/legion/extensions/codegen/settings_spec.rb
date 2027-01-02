# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen do
  describe '.default_settings' do
    it 'enables native generation and review subscriptions by default' do
      expect(described_class.default_settings).to eq(
        generation: { enabled: true, simple_max_occurrences: 10 },
        review:     { enabled: true, max_retries: 2 }
      )
    end

    it 'imports legacy configured zero values without replacing them with defaults' do
      allow(Legion::Settings).to receive(:dig).and_call_original
      allow(Legion::Settings).to receive(:dig).with(:codegen, :self_generate, :tier, :simple_max_occurrences).and_return(0)
      allow(Legion::Settings).to receive(:dig).with(:codegen, :self_generate, :validation, :max_retries).and_return(0)
      expect(described_class.default_settings).to include(generation: { enabled: true, simple_max_occurrences: 0 },
                                                          review:     { enabled: true, max_retries: 0 })
    end
  end
end
