# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe Legion::Extensions::Codegen::Helpers::GeneratedRegistry do
  before { described_class.reset! }

  let(:generation) do
    {
      id:         'gen_001',
      gap_id:     'gap_abc',
      gap_type:   'unmatched_intent',
      tier:       'simple',
      name:       'Legion::Generated::Greeter',
      file_path:  '/tmp/test_generated.rb',
      spec_path:  '/tmp/test_generated_spec.rb',
      confidence: 0.95
    }
  end

  describe '.persist' do
    it 'stores a generation record' do
      described_class.persist(generation: generation)
      expect(described_class.list.size).to eq(1)
    end

    it 'returns the stored record' do
      result = described_class.persist(generation: generation)
      expect(result[:id]).to eq('gen_001')
      expect(result[:status]).to eq('pending')
    end
  end

  describe '.list' do
    before { described_class.persist(generation: generation) }

    it 'returns all records' do
      expect(described_class.list.size).to eq(1)
    end

    it 'filters by status' do
      expect(described_class.list(status: 'pending').size).to eq(1)
      expect(described_class.list(status: 'approved').size).to eq(0)
    end
  end

  describe '.get' do
    before { described_class.persist(generation: generation) }

    it 'returns record by id' do
      record = described_class.get(id: 'gen_001')
      expect(record[:name]).to eq('Legion::Generated::Greeter')
    end

    it 'returns nil for missing id' do
      expect(described_class.get(id: 'missing')).to be_nil
    end
  end

  describe '.update_status' do
    before { described_class.persist(generation: generation) }

    it 'updates the status' do
      described_class.update_status(id: 'gen_001', status: 'approved')
      record = described_class.get(id: 'gen_001')
      expect(record[:status]).to eq('approved')
    end
  end

  describe '.record_usage' do
    before { described_class.persist(generation: generation) }

    it 'increments usage_count' do
      described_class.record_usage(id: 'gen_001')
      record = described_class.get(id: 'gen_001')
      expect(record[:usage_count]).to eq(1)
    end
  end

  describe '.reset!' do
    it 'clears all records' do
      described_class.persist(generation: generation)
      described_class.reset!
      expect(described_class.list).to be_empty
    end
  end
end

# These examples exercise the committed ProjectRequest read shapes, not a live
# Developer workflow installation or a successful Construction runner.
RSpec.describe 'Developer receipt reconciliation' do
  let(:registry) { Legion::Extensions::Codegen::Helpers::GeneratedRegistry }
  let(:request) { { project_ref: 'project-1', request_ref: 'request-1', request_revision: 1, request_digest: 'b' * 64 } }
  let(:assignment) do
    request.merge(schema: 1, scope_ref: 'scope-1', operation_id: 'construct-1', action: 'construct',
                  destination: { function_id: 7 }, effect_receipt_ref: 'receipt-1',
                  source_manifest: [{ path: 'lib/original.rb', sha256: 'c' * 64, byte_length: 10 }])
  end
  let(:bytes) { Legion::JSON.dump(assignment) }
  let(:identity) do
    { scope_ref: 'scope-1', operation_id: 'construct-1', input_ref: 'input-1', input_digest: Digest::SHA256.hexdigest(bytes),
      receipt_ref: 'receipt-1', receipt_digest: 'a' * 64 }
  end
  let(:generation) { identity.merge(id: 'gen-1', name: 'Original', file_path: '/tmp/renamed.rb') }
  let(:receipt) do
    { reference: 'receipt-1', digest: 'a' * 64,
      payload: { schema: 1, action: 'construct', destination: { function_id: 7 }, request: request.merge(tenant_id: 'tenant-1'),
                 input: { reference: 'input-1', digest: identity[:input_digest] },
                 effect: { kind: 'material', identity: 'candidate-1', task_id: 12, root_task_id: 10 }, observed_result: {} } }
  end
  let(:owner) do
    double('ProjectRequest', effect:        { success: true, state: :completed, receipt: receipt },
                             read_material: { success: true, material: bytes })
  end

  before do
    registry.reset!
    stub_const('Legion::Extensions::Developer::Helpers::ProjectRequest', owner)
  end

  it 'reconciles repeated decoded gaps with the original refs and no construction or write' do
    expect(owner).to receive(:effect).with(scope_ref: 'scope-1', operation_id: 'construct-1', task_context: anything)
                                     .twice.and_return(success: true, state: :completed, receipt: receipt)
    expect(Legion::Extensions::Codegen::Runners::FromGap).not_to receive(:generate_runner_method)
    expect(Legion::Extensions::Codegen::Runners::FromGap).not_to receive(:generate_full_extension)
    expect(registry).not_to receive(:persist)
    2.times do
      result = Legion::Extensions::Codegen::Runners::FromGap.generate(**identity, gap_id: 'gap-1')
      expect(result).to include(identity.merge(success: false, reason: :shared_construction_required, activated: false))
    end
  end

  it 'retains a receipt once and records cross-ordered verdicts without activation or retry' do
    first = registry.persist(generation: generation)
    expect(registry.persist(generation: generation)).to eq(first)
    expect(Kernel).not_to receive(:load)
    %i[revise approve revise].each do |verdict|
      result = Legion::Extensions::Codegen::Runners::ReviewHandler.handle_verdict(**identity, generation_id: 'gen-1', verdict: verdict)
      expect(result).to include(success: true, action: :review_recorded, activated: false)
    end
    record = registry.get(id: 'gen-1')
    expect(record).to include(identity.merge(status: 'pending', attempt_count: 0, usage_count: 0))
    expect(Legion::JSON.load(record[:review_verdict])).to include(verdict: 'revise')
    expect(registry.update_status(id: 'gen-1', status: 'approved')).to include(success: false)
    expect(registry.load_on_boot).to eq(0)
  end

  it 'retains the original binding and verdict across named local-store reopen and reconnect' do
    local = Legion::Data::Local
    raise 'local store must start disconnected' if local.connected?

    Dir.mktmpdir('codegen-registry') do |root|
      database = File.join(root, 'test.sqlite3')
      begin
        local.setup(database: database)
        registry.persist(generation: generation)
        registry.review(id: 'gen-1', review: { verdict: :approve })
        local.shutdown
        registry.reset!
        local.setup(database: "#{database}.other")
        expect(registry.get(id: 'gen-1')).to be_nil
        local.shutdown
        local.setup(database: database)
        record = registry.get(id: 'gen-1')
        expect(record).to include(identity.merge(status: 'pending', usage_count: 0))
        expect(Legion::JSON.load(record[:review_verdict])).to include(verdict: 'approve')
        expect(registry.reconcile(generation: record)).to include(reason: :shared_construction_required)
        expect(registry.load_on_boot).to eq(0)
      ensure
        local.shutdown
      end
    end
  end

  it 'rejects changed operation, input and receipt identities' do
    identity.each_key do |key|
      changed = identity.merge(key => key.to_s.end_with?('digest') ? 'd' * 64 : 'different')
      # A different operation cannot resolve the saved original receipt.
      allow(owner).to receive(:effect).with(hash_including(operation_id: 'different')).and_return(success: false)
      expect(registry.reconcile(generation: changed)).to include(success: false, reason: :unknown_identity)
    end
  end

  it 'rejects changed source assignment bytes even when the receipt reference is unchanged' do
    allow(owner).to receive(:read_material).and_return(success: true, material: bytes.sub('original.rb', 'replaced.rb'))
    expect(registry.persist(generation: generation)).to include(success: false, reason: :unknown_identity)
    expect(registry.list).to be_empty
  end

  it 'holds missing, skipped, uncertain and unavailable effects without reporting success' do
    [{ success: false, status: 'task.skipped', outcome: :unavailable },
     { success: true, state: :absent, receipt: nil },
     { success: true, state: :uncertain, receipt: receipt }].each do |effect|
      allow(owner).to receive(:effect).and_return(effect)
      expect(registry.reconcile(generation: identity)).to include(success: false, reason: :unknown_identity)
    end
    hide_const('Legion::Extensions::Developer::Helpers::ProjectRequest')
    expect(registry.reconcile(generation: identity)).to include(success: false, reason: :workflow_unavailable)
  end

  it 'rejects forged request lineage and partial managed identities' do
    receipt[:payload][:request][:request_revision] = 2
    expect(registry.reconcile(generation: identity)).to include(reason: :unknown_identity)
    expect(registry.reconcile(generation: identity.except(:input_ref))).to include(reason: :unknown_identity)
  end

  it 'rejects a review for another receipt without touching the saved row' do
    registry.persist(generation: generation)
    result = Legion::Extensions::Codegen::Runners::ReviewHandler.handle_verdict(generation_id: 'gen-1', verdict: 'approve', receipt_ref: 'other')
    expect(result).to include(success: false, reason: :identity_conflict)
    expect(registry.get(id: 'gen-1')).not_to have_key(:review_verdict)
  end

  it 'does not swallow a transient owner exception on native event delivery' do
    registry.persist(generation: generation)
    allow(owner).to receive(:effect).and_raise(IOError, 'temporarily disconnected')
    expect { Legion::Extensions::Codegen::Runners::FromGap.generate(**identity) }.to raise_error(IOError)
    expect do
      Legion::Extensions::Codegen::Runners::ReviewHandler.handle_verdict(generation_id: 'gen-1', verdict: 'approve')
    end.to raise_error(IOError)
  end

  it 'excludes historical managed approved paths from loading even when owner discovery is unavailable' do
    allow(registry).to receive(:list).with(status: 'approved').and_return([generation.merge(status: 'approved')])
    hide_const('Legion::Extensions::Developer::Helpers::ProjectRequest')
    expect(Kernel).not_to receive(:load)
    expect(registry.load_on_boot).to eq(0)
  end
end
