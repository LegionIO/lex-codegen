# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

RSpec.describe Legion::Extensions::Codegen::Runners::AutoFix do
  describe '#auto_fix' do
    let(:logger) { spy('logger') }

    before { allow(described_class).to receive(:log).and_return(logger) }

    context 'when Legion::LLM is not available' do
      it 'skips a version-only namespace without claiming a model call' do
        stub_const('Legion::LLM', Module.new)
        result = described_class.auto_fix(gem_name: 'lex-fake', runner_class: 'FakeRunner', error_class: 'NoMethodError', backtraces: [])
        expect(result).to eq(success: false, reason: :llm_unavailable)
        expect(logger).not_to have_received(:unknown)
      end

      it 'returns llm_unavailable' do
        result = described_class.auto_fix(
          gem_name: 'lex-fake', runner_class: 'FakeRunner',
          error_class: 'NoMethodError', backtraces: ['line1']
        )
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:llm_unavailable)
        expect(logger).not_to have_received(:unknown)
      end
    end

    context 'when caller identity is passed to Legion::LLM.chat' do
      let(:fake_spec) { double('Gem::Specification', gem_dir: '/fake/gem/dir') }
      let(:expected_source_path) { '/fake/gem/dir/lib/legion/extensions/fake_runner.rb' }

      before do
        llm_spy = Module.new do
          @last_kwargs = nil
          def self.chat(**kwargs)
            @last_kwargs = kwargs
            { content: '' }
          end

          class << self
            attr_reader :last_kwargs
          end
        end
        stub_const('Legion::LLM', llm_spy)
        allow(Gem::Specification).to receive(:find_by_name).and_return(fake_spec)
        allow(File).to receive(:exist?).and_call_original
        allow(File).to receive(:exist?).with(expected_source_path).and_return(true)
        allow(File).to receive(:read).with(expected_source_path).and_return('def foo; end')
      end

      it 'passes caller identity to Legion::LLM.chat' do
        described_class.auto_fix(
          gem_name: 'lex-test', runner_class: 'FakeRunner',
          error_class: 'NoMethodError', backtraces: ['file.rb:10']
        )
        expect(Legion::LLM.last_kwargs[:caller]).to eq({ extension: 'lex-codegen', operation: 'auto_fix' })
      end

      it 'finds the installed file for every Codegen runner without passing its source to a provider' do
        spec = Gem.loaded_specs.fetch('lex-codegen')
        allow(Gem::Specification).to receive(:find_by_name).with('lex-codegen').and_return(spec)
        expect(described_class).not_to receive(:apply_and_test)
        %w[auto_fix from_gap generate review_handler template validate].each do |file|
          path = File.join(spec.gem_dir, 'lib', 'legion', 'extensions', 'codegen', 'runners', "#{file}.rb")
          expect(File).to receive(:read).with(path).and_return('# fixture')
          name = file.split('_').map(&:capitalize).join
          result = described_class.auto_fix(gem_name: 'lex-codegen', runner_class: "Legion::Extensions::Codegen::Runners::#{name}",
                                            error_class: 'NoMethodError', backtraces: [])
          expect(result).to eq(success: false, reason: :no_patch_generated)
        end
        expect(logger).to have_received(:unknown).exactly(6).times
      end

      it 'keeps acronym and digit boundaries across extension and runner names' do
        path = '/fake/gem/dir/lib/legion/extensions/api_client/runners/http2_status.rb'
        allow(File).to receive(:exist?).with(path).and_return(true)
        expect(File).to receive(:read).with(path).and_return('# fixture')
        result = described_class.auto_fix(gem_name: 'lex-test', runner_class: '::Legion::Extensions::APIClient::Runners::HTTP2Status',
                                          error_class: 'NoMethodError', backtraces: [])
        expect(result).to eq(success: false, reason: :no_patch_generated)
      end

      it 'skips missing runner sources before recording a chat attempt' do
        expect(Legion::LLM).not_to receive(:chat)
        result = described_class.auto_fix(gem_name: 'lex-test', runner_class: 'Legion::Extensions::Example::Runners::MissingRunner',
                                          error_class: 'NoMethodError', backtraces: [])
        expect(result).to eq(success: false, reason: :source_not_found)
        expect(logger).not_to have_received(:unknown)
      end

      it 'does not start patch work when the local store is unavailable' do
        allow(described_class).to receive(:extract_patch).and_return('inert fixture')
        allow(described_class).to receive(:local_data_connected?).and_return(false)
        expect(described_class).not_to receive(:apply_and_test)
        result = described_class.auto_fix(gem_name: 'lex-test', runner_class: 'FakeRunner', error_class: 'Fixture', backtraces: [])
        expect(result).to eq(success: false, reason: :data_unavailable)
      end

      it 'does not claim success or a durable ID after a failed write' do
        allow(described_class).to receive(:extract_patch).and_return('inert fixture')
        allow(described_class).to receive(:local_data_connected?).and_return(true)
        allow(described_class).to receive(:apply_and_test).and_return(specs_passed: true, output: 'fixture')
        allow(described_class).to receive(:save_fix).and_return(nil)
        result = described_class.auto_fix(gem_name: 'lex-test', runner_class: 'FakeRunner', error_class: 'Fixture', backtraces: [])
        expect(result).to include(success: false, reason: :persistence_failed, specs_passed: true)
        expect(result).not_to have_key(:fix_id)
      end

      it 'passes reasoning intent to Legion::LLM.chat' do
        described_class.auto_fix(
          gem_name: 'lex-test', runner_class: 'FakeRunner',
          error_class: 'NoMethodError', backtraces: ['file.rb:10']
        )
        expect(Legion::LLM.last_kwargs[:intent]).to eq({ capability: :reasoning })
      end

      it 'marks one chat attempt with counts and the numeric task ID' do
        expect(described_class).not_to receive(:apply_and_test)
        result = described_class.auto_fix(
          gem_name: 'lex-test', runner_class: 'FakeRunner', error_class: 'NoMethodError',
          backtraces: ['private/path.rb:10'], task_id: 12, request_id: 'fixture-id', unrelated: 'private'
        )
        expect(result).to eq(success: false, reason: :no_patch_generated)
        prompt = Legion::LLM.last_kwargs.fetch(:messages).first.fetch(:content)
        expect(logger).to have_received(:unknown).once.with(
          "action=gaia_llm_call source=lex-codegen operation=auto_fix api=chat input_bytes=#{prompt.bytesize} messages=1 task_id=12"
        )
      end

      it 'marks an attempted chat before reporting the original provider exception' do
        error = IOError.new('provider unavailable')
        expect(logger).to receive(:unknown).once.with(a_string_matching(/operation=auto_fix .* messages=1 task_id=12\z/)).ordered
        expect(Legion::LLM).to receive(:chat).once.ordered.and_raise(error)
        expect(described_class).to receive(:handle_exception).with(error, level: :warn, operation: :auto_fix, task_id: 12).ordered
        result = described_class.auto_fix(
          gem_name: 'lex-test', runner_class: 'FakeRunner', error_class: 'NoMethodError', backtraces: [], task_id: 12
        )
        expect(result).to eq(success: false, reason: :error, message: error.message)
      end

      it 'propagates programming errors' do
        error = ArgumentError.new('bad call')
        allow(Legion::LLM).to receive(:chat).and_raise(error)
        expect(described_class).to receive(:handle_exception).with(error, level: :error, handled: false, operation: :auto_fix, task_id: nil)
        expect do
          described_class.auto_fix(gem_name: 'lex-test', runner_class: 'FakeRunner', error_class: 'NoMethodError', backtraces: [])
        end.to raise_error(ArgumentError, 'bad call')
      end
    end

    context 'when gem is not found' do
      let(:missing) { Gem::MissingSpecError.new('lex-nonexistent', Gem::Requirement.new) }

      before do
        stub_const('Legion::LLM', Module.new { def self.chat(**) = { content: 'no patch' } })
        allow(Gem::Specification).to receive(:find_by_name).and_raise(missing)
      end

      it 'returns gem_not_found' do
        expect(described_class).to receive(:handle_exception).with(missing, level: :warn, operation: :auto_fix, task_id: nil)
        result = described_class.auto_fix(
          gem_name: 'lex-nonexistent', runner_class: 'FakeRunner',
          error_class: 'NoMethodError', backtraces: ['line1']
        )
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:gem_not_found)
        expect(logger).not_to have_received(:unknown)
      end
    end
  end

  describe '#approve_fix' do
    context 'when the local store is disconnected' do
      before { allow(Legion::Data::Local).to receive(:connected?).and_return(false) }

      it 'returns data_unavailable' do
        result = described_class.approve_fix(fix_id: 'abc')
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:data_unavailable)
      end
    end
  end

  describe '#reject_fix' do
    context 'when the local store is disconnected' do
      before { allow(Legion::Data::Local).to receive(:connected?).and_return(false) }

      it 'returns data_unavailable' do
        result = described_class.reject_fix(fix_id: 'abc')
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:data_unavailable)
      end
    end
  end

  describe '#list_fixes' do
    context 'when the local store is disconnected' do
      before { allow(Legion::Data::Local).to receive(:connected?).and_return(false) }

      it 'returns empty list' do
        result = described_class.list_fixes
        expect(result[:fixes]).to eq([])
      end
    end
  end

  context 'with a disposable local store' do
    let(:local) { Legion::Data::Local }
    let(:record) { { gem_name: 'lex-test', runner_class: 'Fixture', branch: 'inert', patch: 'inert fixture', specs_passed: false } }

    around do |example|
      raise 'local store must start disconnected' if local.connected?

      Dir.mktmpdir('codegen-local') do |root|
        @database = File.join(root, 'test.sqlite3')
        local.setup(database: @database)
        example.run
      ensure
        local.shutdown
      end
    end

    it 'preserves the pending record and scopes approval and rejection to the current store' do
      id = described_class.send(:save_fix, **record)
      expect(id).to be_a(String)
      expect(described_class.list_fixes(status: 'pending')[:fixes]).to contain_exactly(a_hash_including(record.merge(fix_id: id)))
      expect(described_class.approve_fix(fix_id: id)).to eq(success: true, fix_id: id, status: 'approved')

      local.shutdown
      local.setup(database: "#{@database}.other")
      expect(described_class.list_fixes).to eq(success: true, fixes: [], count: 0)
      expect(described_class.reject_fix(fix_id: id)).to eq(success: false, reason: :not_found)
      other = described_class.send(:save_fix, **record)
      expect(described_class.reject_fix(fix_id: other)).to eq(success: true, fix_id: other, status: 'rejected')

      local.shutdown
      local.setup(database: @database)
      expect(described_class.list_fixes(status: 'approved')[:fixes]).to contain_exactly(a_hash_including(fix_id: id))
      expect(described_class.list_fixes(status: 'rejected')).to eq(success: true, fixes: [], count: 0)
    end

    it 'reports the original constraint error without returning an ID' do
      expect(described_class).to receive(:handle_exception).with(a_kind_of(Sequel::ConstraintViolation), level: :warn, operation: :save_fix)
      expect(described_class.send(:save_fix, **record, gem_name: nil)).to be_nil
      expect(described_class.list_fixes[:count]).to eq(0)
    end

    it 'reports failed reads and writes distinctly from empty results' do
      error = Sequel::DatabaseError.new('fixture unavailable')
      allow(described_class).to receive(:local_data_connection).and_raise(error)
      expect(described_class).to receive(:handle_exception).with(error, level: :warn, operation: :list_fixes)
      expect(described_class.list_fixes).to include(success: false, reason: :persistence_failed, fixes: [], count: 0)
      expect(described_class).to receive(:handle_exception).with(error, level: :warn, operation: :update_fix_status)
      expect(described_class.approve_fix(fix_id: 'missing')).to include(success: false, reason: :error)
    end
  end

  describe '#build_fix_prompt' do
    it 'includes source code and error information' do
      prompt = described_class.send(:build_fix_prompt, 'def foo; end', 'NoMethodError',
                                    ["file.rb:10:in 'bar'"])
      expect(prompt).to include('def foo; end')
      expect(prompt).to include('NoMethodError')
      expect(prompt).to include('file.rb:10')
    end
  end
end
