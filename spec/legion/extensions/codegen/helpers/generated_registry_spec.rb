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

# Public custody shapes from Developer ef90834; no installed workflow is implied.
RSpec.describe 'Developer receipt reconciliation' do
  let(:registry) { Legion::Extensions::Codegen::Helpers::GeneratedRegistry }
  let(:request) { { project_ref: 'project-1', request_ref: 'request-1', request_revision: 1, request_digest: 'b' * 64 } }
  let(:candidate) do
    request.merge(schema: 1, claim: 'project_candidate', scope_ref: 'scope-1', operation_id: 'construct-1',
                  source_set_digest: 'c' * 64, sources: { 'lib/original.rb' => 'original' },
                  manifest: { 'lib/original.rb' => { byte_length: 8, sha256: Digest::SHA256.hexdigest('original') } },
                  diff: [], affected_paths: ['lib/original.rb'])
  end
  let(:candidate_bytes) { Legion::JSON.dump(candidate) }
  let(:candidate_identity) { { candidate_ref: 'candidate-1', candidate_digest: Digest::SHA256.hexdigest(candidate_bytes) } }
  let(:result_document) do
    request.merge(candidate_identity).merge(schema: 1, claim: 'technical_result', outcome: 'constructed',
                                            scope_ref: 'scope-1', operation_id: 'result-1', candidate_manifest: candidate[:manifest])
  end
  let(:result_bytes) { Legion::JSON.dump(result_document) }
  let(:assignment) do
    request.merge(candidate_identity).merge(schema: 1, scope_ref: 'scope-1', operation_id: 'result-1', action: 'result',
                                            destination: { function_id: 19 }, effect_receipt_ref: 'effect-result-1',
                                            outputs: { result: { reference: 'receipt-1', role: 'result', max_bytes: 10_000, expected_absence: true } })
  end
  let(:bytes) { Legion::JSON.dump(assignment) }
  let(:identity) do
    { scope_ref: 'scope-1', operation_id: 'result-1', input_ref: 'input-1', input_digest: Digest::SHA256.hexdigest(bytes),
      receipt_ref: 'receipt-1', receipt_digest: Digest::SHA256.hexdigest(result_bytes) }
  end
  let(:generation) { identity.merge(id: 'gen-1', name: 'Original', file_path: '/tmp/renamed.rb') }
  let(:receipt) do
    { reference: 'effect-result-1', digest: 'a' * 64,
      payload: { schema: 1, action: 'result', destination: { function_id: 19 }, request: request.merge(tenant_id: 'tenant-1'),
                 input: { reference: 'input-1', digest: identity[:input_digest] },
                 effect: { kind: 'material', identity: 'receipt-1', task_id: 12, root_task_id: 10 },
                 observed_result: { success: true, reference: 'receipt-1', digest: identity[:receipt_digest], byte_length: result_bytes.bytesize } } }
  end
  let(:owner) { double('ProjectRequest', effect: { success: true, state: :completed, receipt: receipt }) }

  around do |example|
    Dir.mktmpdir('codegen-receipts') do |root|
      Legion::Data::Local.setup(database: File.join(root, 'receipt.sqlite3'))
      example.run
    ensure
      Legion::Data::Local.shutdown
    end
  end

  before do
    registry.reset!
    allow(owner).to receive(:read_material) do |reference:, **|
      material = { 'input-1' => bytes, 'receipt-1' => result_bytes, 'candidate-1' => candidate_bytes }[reference]
      { success: !material.nil?, material: material }
    end
    stub_const('Legion::Extensions::Developer::Helpers::ProjectRequest', owner)
  end

  it 'reconciles repeated decoded gaps with the original refs and no construction or write' do
    expect(owner).to receive(:effect).with(scope_ref: 'scope-1', operation_id: 'result-1', task_context: anything)
                                     .twice.and_return(success: true, state: :completed, receipt: receipt)
    expect(Legion::Extensions::Codegen::Runners::FromGap).not_to receive(:generate_runner_method)
    expect(Legion::Extensions::Codegen::Runners::FromGap).not_to receive(:generate_full_extension)
    expect(registry).not_to receive(:persist)
    expect(File).not_to receive(:write)
    expect(Kernel).not_to receive(:load)
    2.times do
      result = Legion::Extensions::Codegen::Runners::FromGap.generate(**identity, gap_id: 'gap-1')
      expect(result).to include(identity.merge(candidate_identity).merge(success: false, reason: :shared_construction_required, action: :receipt_reconciled,
                                                                         activated: false))
      expect(result).not_to have_key(:next)
      expect(result).not_to have_key(:status)
    end
  end

  it 'retains a receipt once and records cross-ordered verdicts without activation or retry' do
    first = registry.persist(generation: generation)
    expect(registry.persist(generation: generation.merge(file_path: '/tmp/other.rb', name: 'Changed'))).to eq(first)
    expect(Kernel).not_to receive(:load)
    %i[revise approve revise].each do |verdict|
      result = Legion::Extensions::Codegen::Runners::ReviewHandler.handle_verdict(**identity, generation_id: 'gen-1', verdict: verdict)
      expect(result).to include(success: false, reason: :shared_construction_required, action: :review_recorded, activated: false)
    end
    record = registry.get(id: 'gen-1')
    expect(record).to include(identity.merge(status: 'pending', attempt_count: 0, usage_count: 0))
    expect(Legion::JSON.load(record[:review_verdict])).to include(verdict: 'revise')
    expect(registry.update_status(id: 'gen-1', status: 'approved')).to include(success: false)
    expect(registry.load_on_boot).to eq(0)
    expect(registry.record_usage(id: 'gen-1')).to include(success: false, reason: :managed_effect_retired)
    expect(registry.get(id: 'gen-1')[:usage_count]).to eq(0)
  end

  it 'reconciles the original stored generation ID and refuses a conflicting delayed binding' do
    registry.persist(generation: generation)
    result = Legion::Extensions::Codegen::Runners::FromGap.generate(generation_id: 'gen-1')
    expect(result).to include(identity.merge(success: false, reason: :shared_construction_required, activated: false))
    expect(registry.reconcile(generation: { generation_id: 'gen-1', receipt_ref: 'other' })).to include(reason: :identity_conflict)
    expect(registry.reconcile(generation: { generation_id: 'missing' }.merge(identity))).to include(reason: :unknown_identity)
  end

  it 'carries the original producer identities through native message encoding and decoded runner inputs' do
    registry.persist(generation: generation)
    message = Legion::Extensions::Codegen::Transport::Messages::GapDetected.new(
      generation_id: 'gen-1', gap_id: 'gap-1', type: 'unmatched_intent', priority: 0, encrypt: false
    )
    payload = Legion::JSON.load(message.encode_message)
    expect(payload).to include(generation_id: 'gen-1', type: 'unmatched_intent', priority: 0)
    expect(message.exchange).to eq(Legion::Extensions::Codegen::Transport::Exchanges::Codegen)
    expect(Legion::Extensions::Codegen::Runners::FromGap.generate(**payload)).to include(reason: :shared_construction_required, activated: false)

    review = Legion::Extensions::Codegen::Transport::Messages::CodeReviewRequested.new(generation: registry.get(id: 'gen-1'), encrypt: false)
    review_payload = Legion::JSON.load(review.encode_message)
    expect(review_payload).to include(identity.merge(candidate_identity).merge(generation_id: 'gen-1'))
    expect(review).not_to receive(:validate_payload_size)
    expect(review.publish).to include(success: false, reason: :shared_construction_required, activated: false)
    delayed = Legion::Extensions::Codegen::Transport::Messages::CodeReviewRequested.new(generation: { generation_id: 'gen-1' })
    expect(delayed).not_to receive(:validate_payload_size)
    expect(delayed.publish).to include(identity.merge(success: false, reason: :shared_construction_required))
    conflict = Legion::Extensions::Codegen::Transport::Messages::CodeReviewRequested.new(
      generation: { id: 'gen-1', generation_id: 'unknown-standalone' }
    )
    expect(conflict).not_to receive(:validate_payload_size)
    expect(conflict.publish).to include(success: false, reason: :identity_conflict, activated: false)
    verdict = Legion::Extensions::Codegen::Runners::ReviewHandler.handle_verdict(**review_payload, verdict: 'revise')
    expect(verdict).to include(success: false, action: :review_recorded, activated: false)
    expect(verdict).not_to have_key(:next)
    expect(registry.get(id: 'gen-1')).to include(status: 'pending', usage_count: 0, attempt_count: 0)
  end

  it 'refuses corrupt stored identity instead of treating it as standalone source' do
    registry.persist(generation: generation)
    model = Legion::Data::Model::Local::Codegen::GeneratedFunction.on(database: registry.local_data_connection)
    ['[]', '{"unexpected":"value"}'].each do |identity|
      model.where(id: 'gen-1').update(developer_identity: identity, status: 'approved')
      expect { registry.load_on_boot }.to raise_error(TypeError, /Stored Codegen receipt identity/)
    end
  end

  it 'keeps standalone review publication on the native message contract' do
    message = Legion::Extensions::Codegen::Transport::Messages::CodeReviewRequested.new(
      generation: { generation_id: 'standalone-1', code: 'standalone source' }, encrypt: false
    )
    channel = double('native channel', using_publisher_confirmations?: false)
    exchange = double('native exchange', name: 'codegen', type: :topic, channel: channel)
    allow(message).to receive(:exchange).and_return(exchange)
    expect(exchange).to receive(:publish) do |body, **wire|
      expect(Legion::JSON.load(body)).to include(generation_id: 'standalone-1', runner_code: 'standalone source')
      expect(wire).to include(routing_key: 'eval.code_review.requested', content_type: 'application/json')
    end
    message.publish(content_type: 'application/json')
  end

  it 'refuses managed receipt persistence without its durable Data store' do
    Legion::Data::Local.shutdown
    expect(owner).not_to receive(:effect)
    expect(registry.persist(generation: generation)).to include(success: false, reason: :data_unavailable)
    expect(registry.list).to be_empty
  end

  it 'requires an actual generation ID before persisting a managed binding' do
    [nil, ''].each do |id|
      expect(registry.persist(generation: generation.merge(id: id))).to include(success: false, reason: :invalid_generation)
    end
    expect(registry.list).to be_empty
  end

  %i[persist update_status].each do |operation|
    it "refuses #{operation} if durable Data disconnects during the owner read" do
      registry.persist(generation: generation) if operation == :update_status
      allow(owner).to receive(:effect) do
        Legion::Data::Local.shutdown
        { success: true, state: :completed, receipt: receipt }
      end
      result = if operation == :persist
                 registry.persist(generation: generation)
               else
                 registry.update_status(id: 'gen-1', status: 'pending', review: { verdict: :approve })
               end
      expect(result).to include(success: false, reason: :data_unavailable)
      expect(registry.list).to be_empty
    end
  end

  it 'binds owner-supplied historical source proof without changing its original fields' do
    Dir.mktmpdir('codegen-history') do |root|
      path = File.join(root, 'renamed.rb')
      File.write(path, 'changed')
      original = registry.persist(generation: generation.except(*registry::IDENTITY_FIELDS).merge(file_path: path, attempt_count: 3))
      registry.update_status(id: 'gen-1', status: 'approved')
      source = { source_path: 'lib/original.rb', source_digest: Digest::SHA256.hexdigest('original') }
      mapped = generation.merge(source)
      expect(registry.persist(generation: mapped)).to include(reason: :source_mismatch)
      File.write(path, 'original')
      bound = registry.persist(generation: mapped)
      expect(bound).to include(identity.merge(candidate_identity).merge(source).merge(id: 'gen-1', file_path: path, attempt_count: 3, status: 'approved'))
      expect(bound[:created_at]).to eq(original[:created_at])
      expect(registry.persist(generation: mapped.merge(file_path: '/tmp/other.rb'))).to eq(bound)
      expect(Kernel).not_to receive(:load)
      expect(registry.load_on_boot).to eq(0)
    end
  end

  context 'with optional Developer LOCAL custody' do
    let(:native_context) { { task_id: 21, principal_source: :process, principal_id: 'owner-1', principal_type: :human } }
    let(:local_owner) { double('LocalProjectRequest') }

    around do |example|
      previous = Thread.current[:legion_context]
      Thread.current[:legion_context] = native_context
      example.run
    ensure
      Thread.current[:legion_context] = previous
    end

    before do
      stub_const('Legion::Extensions::Developer::Helpers::LocalProjectRequest', local_owner)
      allow(local_owner).to receive(:local_candidate?).with(task_context: native_context).and_return(true)
    end

    it 'reads the original LOCAL receipt and all material under the unchanged native context' do
      local_receipt = receipt.merge(payload: receipt[:payload].merge(request: request, effect: { kind: 'material', identity: 'receipt-1', task_id: 12 }))
      expect(owner).not_to receive(:effect)
      expect(local_owner).to receive(:effect).with(scope_ref: 'scope-1', operation_id: 'result-1', task_context: native_context)
                                             .and_return(success: true, state: :completed, receipt: local_receipt)
      { 'input-1' => bytes, 'receipt-1' => result_bytes, 'candidate-1' => candidate_bytes }.each do |reference, material|
        expect(local_owner).to receive(:read_material).with(hash_including(reference: reference, task_context: native_context))
                                                      .and_return(success: true, material: material)
      end
      result = Legion::Extensions::Codegen::Runners::FromGap.generate(**identity)
      expect(result).to include(identity.merge(candidate_identity).merge(action: :receipt_reconciled, activated: false))
    end

    it 'keeps a refused LOCAL read unknown without trying fleet custody' do
      expect(local_owner).to receive(:effect).and_return(success: false, reason: :local_owner_unavailable)
      expect(owner).not_to receive(:effect)
      expect(registry.reconcile(generation: identity)).to include(success: false, reason: :unknown_identity)
    end

    it 'retains fleet custody when the native owner classifies the invocation as fleet' do
      native_context[:tenant_id] = 'tenant-1'
      allow(local_owner).to receive(:local_candidate?).with(task_context: native_context).and_return(false)
      expect(local_owner).not_to receive(:effect)
      expect(registry.reconcile(generation: identity)).to include(action: :receipt_reconciled, activated: false)
    end
  end

  it 'retains the original binding and verdict across named local-store reopen and reconnect' do
    local = Legion::Data::Local
    local.shutdown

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
        expect(registry.reconcile(generation: record)).to include(action: :receipt_reconciled)
        expect(registry.load_on_boot).to eq(0)
      ensure
        local.shutdown
      end
    end
  end

  it 'requires result and candidate custody reads with their exact role and digest' do
    expect(owner).to receive(:read_material).with(scope_ref: 'scope-1', operation_id: 'result-1', reference: 'receipt-1',
                                                  digest: identity[:receipt_digest], role: 'result', task_context: anything)
                                            .and_return(success: true, material: result_bytes)
    expect(owner).to receive(:read_material).with(scope_ref: 'scope-1', operation_id: 'result-1', reference: 'candidate-1',
                                                  digest: candidate_identity[:candidate_digest], role: 'candidate', task_context: anything)
                                            .and_return(success: true, material: candidate_bytes)
    expect(registry.reconcile(generation: identity)).to include(success: false, reason: :shared_construction_required, action: :receipt_reconciled)
  end

  it 'refuses a terminal refusal without claiming constructed material' do
    allow(owner).to receive(:effect).and_return(success: true, state: :refused, receipt: receipt)
    expect(owner).not_to receive(:read_material).with(hash_including(role: 'result'))
    expect(registry.reconcile(generation: identity)).to include(success: false, reason: :construction_refused)
  end

  it 'rejects the old conflation of effect receipt and technical result' do
    changed = identity.merge(receipt_ref: receipt[:reference], receipt_digest: receipt[:digest])
    expect(registry.reconcile(generation: changed)).to include(success: false, reason: :unknown_identity)
  end

  it 'rejects changed or absent candidate and result bytes' do
    %w[candidate-1 receipt-1].each do |reference|
      allow(owner).to receive(:read_material).with(hash_including(reference: reference)).and_return(success: true, material: '{}')
      expect(registry.reconcile(generation: identity)).to include(success: false, reason: :unknown_identity)
    end
  end

  context 'with a result whose own digest matches but whose candidate manifest differs' do
    let(:result_document) { super().merge(candidate_manifest: {}) }

    it 'refuses reconciliation' do
      expect(registry.reconcile(generation: identity)).to include(success: false, reason: :unknown_identity)
    end
  end

  context 'with an internally inconsistent immutable candidate manifest' do
    let(:candidate) { super().merge(sources: { 'lib/original.rb' => 'changed' }) }

    it 'refuses the result even when result and candidate repeat the same manifest' do
      expect(registry.reconcile(generation: identity)).to include(success: false, reason: :unknown_identity)
    end
  end

  context 'with constructed result lineage that differs from the assignment' do
    let(:result_document) { super().merge(request_revision: 2) }

    it 'refuses reconciliation' do
      expect(registry.reconcile(generation: identity)).to include(success: false, reason: :unknown_identity)
    end
  end

  it 'rejects an acknowledgement with a changed length, reference, digest or success' do
    { byte_length: 1, reference: 'other', digest: 'f' * 64, success: false }.each do |key, value|
      original = receipt[:payload][:observed_result][key]
      receipt[:payload][:observed_result][key] = value
      expect(registry.reconcile(generation: identity)).to include(success: false, reason: :unknown_identity)
      receipt[:payload][:observed_result][key] = original
    end
  end

  it 'preserves an unbound historical row rather than relabeling it' do
    original = registry.persist(generation: generation.except(*registry::IDENTITY_FIELDS))
    expect(registry.persist(generation: generation)).to include(success: false, reason: :identity_conflict)
    expect(registry.get(id: 'gen-1')).to eq(original)
  end

  it 'rejects changed operation, input and receipt identities' do
    identity.merge(candidate_identity).each_key do |key|
      changed = identity.merge(candidate_identity).merge(key => key.to_s.end_with?('digest') ? 'd' * 64 : 'different')
      # A different operation cannot resolve the saved original receipt.
      allow(owner).to receive(:effect).with(hash_including(operation_id: 'different')).and_return(success: false)
      expect(registry.reconcile(generation: changed)).to include(success: false, reason: :unknown_identity)
    end
  end

  it 'rejects changed source assignment bytes even when the receipt reference is unchanged' do
    allow(owner).to receive(:read_material).and_return(success: true, material: bytes.sub('candidate-1', 'candidate-2'))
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
    expect(registry.get(id: 'gen-1')[:review_verdict]).to be_nil
  end

  it 'refuses an unknown managed verdict without recording it' do
    registry.persist(generation: generation)
    result = registry.review(id: 'gen-1', review: { verdict: :other })
    expect(result).to include(success: false, reason: :unknown_verdict, activated: false)
    expect(registry.get(id: 'gen-1')[:review_verdict]).to be_nil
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
