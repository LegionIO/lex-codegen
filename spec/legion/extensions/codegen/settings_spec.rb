# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen do
  describe '.default_settings' do
    it 'enables native generation and review subscriptions by default' do
      expect(described_class.default_settings).to eq(
        generation: { enabled: true },
        review:     { enabled: true }
      )
    end
  end
end
