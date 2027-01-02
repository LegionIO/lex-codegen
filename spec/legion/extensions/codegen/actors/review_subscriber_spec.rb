# frozen_string_literal: true

require 'spec_helper'

# ReviewSubscriber requires Legion::Extensions::Actors::Subscription (LegionIO runtime).
# In standalone gem specs the base class is unavailable, so the actor file early-returns.
RSpec.describe 'Legion::Extensions::Codegen::Actor::ReviewSubscriber' do
  it 'is not loaded without the LegionIO runtime' do
    expect(defined?(Legion::Extensions::Codegen::Actor::ReviewSubscriber)).to be_falsey
  end
end

RSpec.describe 'ReviewSubscriber native runner dispatch' do
  it 'selects the existing owner and preserves task lifecycle controls' do
    base = Class.new do
      def self.use_runner(value) = @use_runner = value
      def self.generate_task(value) = @generate_task = value
      def self.check_subtask(value) = @check_subtask = value
    end
    stub_const('Legion::Extensions::Actors::Subscription', base)
    stub_const('Legion::Extensions::Codegen::Actor', Module.new)
    load File.expand_path('../../../../../lib/legion/extensions/codegen/actors/review_subscriber.rb', __dir__)
    actor = Legion::Extensions::Codegen::Actor::ReviewSubscriber
    expect(actor.new.runner_class).to eq(Legion::Extensions::Codegen::Runners::ReviewHandler)
    expect(actor.new.runner_function).to eq('handle_verdict')
    expect(actor.new.queue).to eq(Legion::Extensions::Codegen::Transport::Queues::ReviewCompleted)
    expect(actor.instance_variable_get(:@use_runner)).to be(true)
    expect(actor.instance_variable_get(:@generate_task)).to be(false)
    expect(actor.instance_variable_get(:@check_subtask)).to be(true)
    expect(actor.instance_methods(false)).not_to include(:action)

    instance = actor.new
    allow(instance).to receive(:settings).and_return(review: { enabled: true })
    expect(instance.enabled?).to be(true)
    allow(instance).to receive(:settings).and_return(review: { enabled: false })
    expect(instance.enabled?).to be(false)
  end
end
