# frozen_string_literal: true

require 'spec_helper'
require 'tempfile'

RSpec.describe Legion::Extensions::Codegen::Runners::FromGap do
  subject(:runner) { Object.new.extend(described_class) }

  shared_context 'with a connected host' do
    let(:chat) { spy('native chat') }
    let(:logged) { spy('logger') }
    let(:connected) { true }
    let(:pinned_route) { { provider: 'vllm', instance: 'helios-0001', model: 'gemma-4-31b-it', maximum_attempts: 1, max_tokens: 65_536 } }

    before do
      host = chat
      available = connected
      stub_const('Legion::LLM', Module.new)
      stub_const('Legion::LLM::VERSION', '0.16.61')
      stub_const('Legion::LLM::LLMError', Class.new(StandardError))
      stub_const('Legion::LLM::Helper', Module.new do
        define_method(:llm_connected?) { available }
        define_method(:llm_chat) { |**args| host.call(**args) }
      end)
      allow(runner).to receive(:log).and_return(logged)
    end
  end

  describe '.generate' do
    let(:simple_gap) do
      { id: 'gap_001', type: :unmatched_intent, intent: 'greet user', occurrence_count: 3, priority: 0.8 }
    end

    let(:complex_gap) do
      { id: 'gap_002', type: :unmatched_intent, intent: 'manage deployments', occurrence_count: 15, priority: 0.9 }
    end

    it 'classifies simple gaps and calls generate_runner_method' do
      expect(described_class).to receive(:generate_runner_method).with(gap: simple_gap).and_return({ success: true })
      described_class.generate(gap: simple_gap)
    end

    it 'classifies complex gaps and calls generate_full_extension' do
      expect(described_class).to receive(:generate_full_extension).with(gap: complex_gap).and_return({ success: true })
      described_class.generate(gap: complex_gap)
    end

    it 'returns generation metadata on success' do
      allow(described_class).to receive(:generate_runner_method).and_return({
                                                                              success: true, generation_id: 'gen_001', file_path: '/tmp/test.rb'
                                                                            })
      result = described_class.generate(gap: simple_gap)
      expect(result[:success]).to be true
    end

    it 'normalizes decoded fields without inferring a standalone generation' do
      expected_gap = { id: 'gap_event', type: :unmatched_intent, intent: 'greet user',
                       occurrence_count: 1, priority: 0.5, metadata: {} }
      expect(Legion::Extensions::Codegen::Helpers::GeneratedRegistry).to receive(:reconcile).with(generation: expected_gap)
                                                                                            .and_call_original
      expect(described_class).not_to receive(:generate_runner_method)
      result = described_class.generate(gap_id: 'gap_event', gap_type: 'unmatched_intent', intent: 'greet user',
                                        max_tokens: 2048, task_id: 42)
      expect(result).to include(success: false, reason: :unknown_identity)
    end

    it 'preserves historical aliases, zero values and metadata for reconciliation' do
      metadata = { source: 'application' }
      expected_gap = { id: 'gap_event', type: :unmatched_intent, intent: 'greet user',
                       occurrence_count: 0, priority: 0, metadata: metadata }
      expect(Legion::Extensions::Codegen::Helpers::GeneratedRegistry).to receive(:reconcile).with(generation: expected_gap)
                                                                                            .and_call_original
      result = described_class.generate(gap: nil, id: 'gap_event', type: 'unmatched_intent', intent: 'greet user',
                                        occurrence_count: 0, priority: 0, metadata: metadata)
      expect(result).to include(success: false, reason: :unknown_identity)
    end

    it 'uses the explicit gap without mixing decoded fields into it' do
      expect(described_class).to receive(:generate_runner_method).with(gap: simple_gap).and_return({ success: true })
      described_class.generate(gap: simple_gap, gap_id: 'other', gap_type: 'existing_file', intent: 'other')
    end
  end

  describe '.generate_runner_method' do
    let(:gap) { { id: 'gap_001', type: :unmatched_intent, intent: 'greet user', priority: 0.8 } }

    context 'when LLM is unavailable' do
      it 'returns failure' do
        expect(described_class).not_to receive(:output_dir)
        result = described_class.generate_runner_method(gap: gap)
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:llm_unavailable)
      end
    end

    context 'when LLM is available' do
      include_context 'with a connected host'

      let(:llm_response) do
        double('response', content: <<~RUBY)
          # frozen_string_literal: true

          module Legion
            module Generated
              module Greeter
                extend self

                def greet(name: 'world')
                  { success: true, greeting: "Hello \#{name}" }
                end
              end
            end
          end
        RUBY
      end

      before do
        allow(chat).to receive(:call).and_return(llm_response)
        allow(runner).to receive(:write_generated_file).and_return('review.rb')
      end

      it 'uses the native helper once and retains a legacy content reader' do
        result = runner.generate_runner_method(gap: gap, task_id: 'task')
        expect(result).to include(success: true, code: llm_response.content, generation_id: a_string_starting_with('gen_'))
        expect(chat).to have_received(:call).once.with(hash_including(
                                                         message: a_string_including('greet user'), tools: [], tool_choice: { mode: :none }, debate: false,
                                                         caller: a_hash_including(operation: 'generate_runner_method')
                                                       ))
        expect(logged).to have_received(:unknown).once.with(a_string_including('operation=generate_runner_method', result[:generation_id]))
      end

      it 'forwards an explicit max_tokens override unchanged' do
        result = runner.generate_runner_method(gap: gap, max_tokens: 65_536)

        expect(result).to include(success: true)
        expect(chat).to have_received(:call).once.with(hash_including(max_tokens: 65_536))
      end

      it 'leaves max_tokens absent when the caller omits it' do
        runner.generate_runner_method(gap: gap)

        expect(chat).to have_received(:call).once.with(hash_not_including(:max_tokens))
      end

      it 'preserves the route, single attempt and output budget through generate' do
        result = runner.generate(gap: gap, **pinned_route)

        expect(result).to include(success: true)
        expect(chat).to have_received(:call).once.with(hash_including(pinned_route))
      end

      it 'uses canonical message content for the proposed runner' do
        allow(chat).to receive(:call).and_return(Data.define(:message).new({ content: 'candidate' }))
        expect(runner.generate(gap: gap)).to include(success: true, code: 'candidate')
      end

      it 'leaves the companion pending until a reviewer supplies a behavioral example' do
        result = runner.generate_runner_method(gap: gap.merge(intent: "count a team's requests"))
        expect(result.fetch(:spec_code)).to eq(<<~RUBY)
          # frozen_string_literal: true

          RSpec.describe 'Generated handler' do
            it 'needs a reviewed example with an input and expected result'
          end
        RUBY
        expect(runner).to have_received(:write_generated_file).with("#{result[:generation_id]}_spec", result[:spec_code])
        expect(chat).to have_received(:call).once
      end

      it 'does not write an empty proposal' do
        allow(chat).to receive(:call).and_return({ message: { content: ' ' } })
        expect(runner.generate_runner_method(gap: gap)).to include(success: false, reason: :llm_empty_response)
        expect(runner).not_to have_received(:write_generated_file)
      end

      it 'reports an operational failure once and preserves the error message' do
        error = Legion::LLM::LLMError.new('no candidate')
        allow(chat).to receive(:call).and_raise(error)
        expect(runner).to receive(:handle_exception).with(error, level: :warn, operation: :generate_runner_method,
generation_id: a_string_starting_with('gen_'))
        expect(runner.generate(gap: gap)).to include(success: false, reason: :generation_failed, error: 'no candidate')
        expect(chat).to have_received(:call).once
      end

      it 'propagates programming errors without a second attempt' do
        allow(chat).to receive(:call).and_raise(NoMethodError, 'unexpected protocol change')
        expect { runner.generate(gap: gap) }.to raise_error(NoMethodError, /unexpected protocol change/)
        expect(chat).to have_received(:call).once
      end

      it 'declines a pre-keyword helper before calling it' do
        stub_const('Legion::LLM::VERSION', '0.16.60')
        expect(runner.generate_runner_method(gap: gap)).to include(success: false, reason: :llm_unavailable)
        expect(chat).not_to have_received(:call)
      end

      context 'when the host has stopped' do
        let(:connected) { false }

        it 'does not dispatch' do
          expect(runner.generate_runner_method(gap: gap)).to include(success: false, reason: :llm_unavailable)
          expect(chat).not_to have_received(:call)
        end
      end
    end
  end

  describe '.implement_stub' do
    let(:stub_file) { Tempfile.new(['stub', '.rb']) }
    let(:stub_content) { "# frozen_string_literal: true\n\nmodule Example; end\n" }
    let(:context) { { name: 'lex-focus', category: :cognition, description: 'attention focus', metaphor: 'spotlight' } }

    before do
      stub_file.write(stub_content)
      stub_file.rewind
    end
    after do
      stub_file.close
      stub_file.unlink
    end

    context 'when LLM is unavailable' do
      it 'returns llm_unavailable' do
        result = described_class.implement_stub(file_path: stub_file.path, context: context)
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:llm_unavailable)
      end
    end

    context 'when file path is outside the allowed output directory' do
      include_context 'with a connected host'

      it 'returns path_not_allowed' do
        result = runner.implement_stub(file_path: '/etc/passwd', context: context)
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:path_not_allowed)
        expect(chat).not_to have_received(:call)
      end

      it 'rejects traversal attempts' do
        result = runner.implement_stub(file_path: '/tmp/../etc/hosts', context: context)
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:path_not_allowed)
      end

      it 'rejects a real Ruby file outside the configured output directory' do
        Dir.mktmpdir do |other_dir|
          allow(runner).to receive(:output_dir).and_return(other_dir)
          expect(runner.implement_stub(file_path: stub_file.path, context: context)).to include(success: false, reason: :path_not_allowed)
        end
        expect(chat).not_to have_received(:call)
      end

      it 'honors the host runner path and expands a home-relative override' do
        allow(runner).to receive(:require).with('legion/mcp/settings').and_return(false)
        allow(Legion::Settings).to receive(:[]).and_call_original
        allow(Legion::Settings).to receive(:[]).with(:codegen)
                                               .and_return({ self_generate: { runner_method: { output_dir: '~/custom-runner-root' } } })
        expect(runner.send(:output_dir)).to eq(File.join(Dir.home, 'custom-runner-root'))
      end

      it 'rejects a symlink in the configured output directory' do
        Dir.mktmpdir do |approved_dir|
          allow(runner).to receive(:output_dir).and_return(approved_dir)
          link = File.join(approved_dir, 'alias.rb')
          File.symlink(stub_file.path, link)
          expect(runner.implement_stub(file_path: link, context: context)).to include(success: false, reason: :path_not_allowed)
        end
        expect(chat).not_to have_received(:call)
      end
    end

    context 'when LLM is available' do
      include_context 'with a connected host'

      let(:generated_code) { "# frozen_string_literal: true\n\nmodule Example\n  def run = { success: true }\nend\n" }
      let(:llm_response) { double('response', content: generated_code) }

      before do
        allow(chat).to receive(:call).and_return(llm_response)
        allow(runner).to receive(:output_dir).and_return(File.dirname(stub_file.path))
      end

      it 'returns success with generated code' do
        result = runner.implement_stub(file_path: stub_file.path, context: context)
        expect(result[:success]).to be true
        expect(result[:code]).to include('module Example')
        expect(result[:file_path]).to eq(stub_file.path)
      end

      it 'keeps the pinned route and output budget without letting caller options override generation controls' do
        result = runner.implement_stub(file_path: stub_file.path, context: context, **pinned_route, debate: true, tools: [:other])

        expect(result).to include(success: true, code: generated_code)
        expect(chat).to have_received(:call).once.with(hash_including(pinned_route.merge(tools: [], debate: false)))
        expect(File.read(stub_file.path)).to eq(stub_content)
      end

      it 'reads the stub file' do
        allow(File).to receive(:read).and_call_original
        runner.implement_stub(file_path: stub_file.path, context: context)
        expect(File).to have_received(:read).with(stub_file.path)
      end

      it 'passes one complete prompt to the host and leaves the stub unchanged for review' do
        allow(chat).to receive(:call).and_return(Data.define(:message).new({ content: generated_code }))
        result = runner.implement_stub(file_path: stub_file.path, context: context, task_id: 'task')
        expect(result).to include(success: true, code: generated_code)
        expect(File.read(stub_file.path)).to eq(stub_content)
        expect(chat).to have_received(:call).once.with(
          message: a_string_including('attention focus', 'spotlight', stub_content),
          system: described_class::STUB_IMPLEMENTATION_INSTRUCTIONS, tools: [], tool_choice: { mode: :none }, debate: false,
          caller: a_hash_including(extension: 'lex-codegen', component: 'from_gap', operation: 'implement_stub',
                                   requested_by: a_hash_including(type: :service))
        )
        expect(logged).to have_received(:unknown).once.with(a_string_including('operation=implement_stub', 'extension=lex-focus'))
      end

      it 'accepts the legacy hash response' do
        allow(chat).to receive(:call).and_return({ content: generated_code })
        expect(runner.implement_stub(file_path: stub_file.path, context: context)).to include(success: true, code: generated_code)
      end

      it 'extracts code from markdown fences' do
        fenced = "Here's the code:\n```ruby\n# frozen_string_literal: true\n\nreal_code\n```\n"
        allow(llm_response).to receive(:content).and_return(fenced)
        result = runner.implement_stub(file_path: stub_file.path, context: context)
        expect(result[:code]).to include('real_code')
        expect(result[:code]).not_to include('```')
      end

      it 'returns empty response failure when LLM returns empty string' do
        allow(llm_response).to receive(:content).and_return('')
        result = runner.implement_stub(file_path: stub_file.path, context: context)
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:llm_empty_response)
      end

      it 'returns empty response failure when LLM returns nil' do
        allow(chat).to receive(:call).and_return(nil)
        result = runner.implement_stub(file_path: stub_file.path, context: context)
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:llm_empty_response)
      end
    end

    context 'when file read fails' do
      include_context 'with a connected host'

      it 'records the original error and returns generation_error' do
        allow(runner).to receive(:output_dir).and_return(File.dirname(stub_file.path))
        error = IOError.new('unreadable')
        allow(File).to receive(:read).and_call_original
        allow(File).to receive(:read).with(stub_file.path).and_raise(error)
        expect(runner).to receive(:handle_exception).with(error, level: :warn, operation: :implement_stub)
        result = runner.implement_stub(file_path: stub_file.path, context: context)
        expect(result[:success]).to be false
        expect(result[:reason]).to eq(:generation_error)
        expect(chat).not_to have_received(:call)
      end
    end
  end

  describe '.generate_full_extension' do
    let(:gap) { { id: 'gap_002', intent: 'manage deployments', occurrence_count: 15 } }

    context 'when Generate runner is available' do
      it 'delegates to scaffold_extension' do
        expect(Legion::Extensions::Codegen::Runners::Generate).to receive(:scaffold_extension).and_return(
          { success: true, path: '/tmp/lex-deploy', files_created: 10 }
        )
        result = described_class.generate_full_extension(gap: gap)
        expect(result[:success]).to be true
      end
    end
  end

  describe '.generate_existing_file multi-file coordination' do
    include_context 'with a connected host'

    let(:vault_source) do
      <<~RUBY
        # frozen_string_literal: true

        module Legion
          module Crypt
            class Vault
              def self.consumer_update_mutex(cluster_name)
                Mutex.new
              end
            end
          end
        end
      RUBY
    end

    let(:leases_source) do
      <<~RUBY
        # frozen_string_literal: true

        module Legion
          module Crypt
            class Vault
              module Leases
                def switch_lease(name)
                  :pending
                end
              end
            end
          end
        end
      RUBY
    end

    let(:gap) do
      {
        id: 'gap_63', type: :existing_file,
        intent: 'Serialize consumer updates across handoff.',
        repro: 'Handoff commits while the consumer lease is revoked.',
        target_sources: [
          { path: 'lib/legion/crypt/vault/leases.rb', source: leases_source },
          { path: 'lib/legion/crypt/vault.rb', source: vault_source }
        ]
      }
    end

    it 'sends the sibling API contract with the producer\'s exact names to the model' do
      captured = nil
      allow(chat).to receive(:call) do |**args|
        captured = args[:message]
        { message: { content: leases_source } }
      end
      allow(described_class).to receive(:output_dir).and_return(Dir.mktmpdir('from-gap-'))

      result = described_class.generate(gap: gap)

      expect(result).to include(success: true, target_path: 'lib/legion/crypt/vault/leases.rb')
      expect(captured).to include('Target file: lib/legion/crypt/vault/leases.rb')
      expect(captured).to include('Sibling file: lib/legion/crypt/vault.rb')
      expect(captured).to include('def self.consumer_update_mutex(cluster_name)')
      expect(captured).not_to include('consumer_update_mutex_for')
    end

    it 'rejects a proposal that calls a sibling API the sibling files do not define' do
      bad_code = leases_source.sub(':pending', "Legion::Crypt::Vault.consumer_update_mutex_for(:rabbitmq)\n                  :pending")
      allow(chat).to receive(:call).and_return({ message: { content: bad_code } })
      allow(described_class).to receive(:output_dir).and_return(Dir.mktmpdir('from-gap-'))

      result = described_class.generate(gap: gap)

      expect(result).to include(success: false, reason: :cross_file_api_mismatch)
      expect(result[:missing_methods]).to include('consumer_update_mutex_for')
    end

    it 'accepts a proposal that calls the sibling API the sibling file actually defines' do
      good_code = leases_source.sub(':pending', "Legion::Crypt::Vault.consumer_update_mutex(:rabbitmq)\n                  :pending")
      allow(chat).to receive(:call).and_return({ message: { content: good_code } })
      allow(described_class).to receive(:output_dir).and_return(Dir.mktmpdir('from-gap-'))

      result = described_class.generate(gap: gap)

      expect(result).to include(success: true, target_path: 'lib/legion/crypt/vault/leases.rb')
    end

    it 'announces sibling API removals and additions in the contract' do
      require 'legion/extensions/codegen/helpers/sibling_context'
      siblings = [{ path: 'lib/legion/crypt/vault.rb', source: vault_source,
                    api_removed: %w[publish_entitled?], api_added: %w[consumer_update_mutex] }]
      contract = Legion::Extensions::Codegen::Helpers::SiblingContext.sibling_api_contract(siblings: siblings)

      expect(contract).to include('REMOVED these previously defined methods: publish_entitled?')
      expect(contract).to include('Do not call them')
      expect(contract).to include('ADDED these new methods: consumer_update_mutex')
    end

    it 'rejects a proposal that is not valid Ruby' do
      truncated = "#{leases_source.lines.first(10).join}if\n  :incomplete"
      allow(chat).to receive(:call).and_return({ message: { content: truncated } })

      result = described_class.generate(gap: gap)

      expect(result).to include(success: false, reason: :invalid_ruby)
      expect(chat).to have_received(:call)
    end

    it 'omits sibling context when the gap has a single target' do
      single = gap.merge(target_sources: gap[:target_sources].first(1))

      prompt = runner.send(:existing_file_prompt, gap: single, target: single[:target_sources].first)

      expect(prompt).to include('Target file: lib/legion/crypt/vault/leases.rb')
      expect(prompt).not_to include('Sibling file:')
    end
  end
end
