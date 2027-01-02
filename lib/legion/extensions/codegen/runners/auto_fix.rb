# frozen_string_literal: true

require 'securerandom'
require 'legion/logging'
require 'legion/settings'
require 'legion/data/helper'
require 'legion/data/local'

module Legion
  module Extensions
    module Codegen
      module Runners
        module AutoFix
          include Legion::Data::Helper
          include Legion::Logging::Helper
          extend self

          def auto_fix(gem_name:, runner_class:, error_class:, backtraces:, **context)
            # A host can load the optional legion-llm version without starting its chat service.
            return { success: false, reason: :llm_unavailable } unless defined?(Legion::LLM) && Legion::LLM.respond_to?(:chat)

            task_id = context[:task_id] if context[:task_id].is_a?(Integer) && context[:task_id].positive?
            spec = begin
              Gem::Specification.find_by_name(gem_name)
            rescue LoadError => e
              handle_exception(e, level: :warn, operation: :auto_fix, task_id: task_id)
              nil
            end
            return { success: false, reason: :gem_not_found } unless spec

            source_file = locate_source(spec, runner_class)
            return { success: false, reason: :source_not_found } unless source_file

            source = ::File.read(source_file)
            prompt = build_fix_prompt(source, error_class, backtraces)
            messages = [{ role: 'user', content: prompt }]
            correlation = " task_id=#{task_id}" if task_id
            log.unknown 'action=gaia_llm_call source=lex-codegen operation=auto_fix api=chat ' \
                        "input_bytes=#{prompt.bytesize} messages=#{messages.size}#{correlation}"
            fix_response = Legion::LLM.chat( # rubocop:disable Legion/HelperMigration/DirectLlm
              messages: messages,
              caller:   { extension: 'lex-codegen', operation: 'auto_fix' },
              intent:   { capability: :reasoning }
            )

            patch = extract_patch(fix_response)
            return { success: false, reason: :no_patch_generated } unless patch
            return { success: false, reason: :data_unavailable } unless local_data_connected?

            branch = "fix/#{gem_name}-#{::Time.now.to_i}"
            apply_result = apply_and_test(spec.gem_dir, branch, source_file, patch)

            fix_id = save_fix(gem_name: gem_name, runner_class: runner_class,
                              branch: branch, patch: patch,
                              specs_passed: apply_result[:specs_passed],
                              spec_output: apply_result[:output])
            return { success: false, reason: :persistence_failed, branch: branch, specs_passed: apply_result[:specs_passed] } unless fix_id

            { success: apply_result[:specs_passed], fix_id: fix_id, branch: branch,
              specs_passed: apply_result[:specs_passed] }
          rescue ArgumentError, NameError, TypeError => e
            handle_exception(e, level: :error, handled: false, operation: :auto_fix, task_id: task_id)
            raise
          rescue StandardError => e
            handle_exception(e, level: :warn, operation: :auto_fix, task_id: task_id)
            { success: false, reason: :error, message: e.message }
          end

          def approve_fix(fix_id:, **)
            update_fix_status(fix_id, 'approved')
          end

          def reject_fix(fix_id:, **)
            update_fix_status(fix_id, 'rejected')
          end

          def list_fixes(status: nil, **)
            ds = fix_records
            return { success: false, reason: :data_unavailable, fixes: [], count: 0 } unless ds

            ds = ds.where(status: status) if status
            fixes = ds.order(Sequel.desc(:created_at)).limit(50).all
            { success: true, fixes: fixes, count: fixes.size }
          rescue Sequel::Error, IOError, SystemCallError => e
            handle_exception(e, level: :warn, operation: :list_fixes)
            { fixes: [], count: 0, success: false, reason: :persistence_failed }
          end

          private

          def locate_source(spec, runner_class)
            relative = runner_class.delete_prefix('::').gsub('::', '/').delete_prefix('Legion/Extensions/')
                                   .gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2')
                                   .gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
            return unless relative.match?(%r{\A\w+(?:/\w+)*\z})

            path = ::File.join(spec.gem_dir, 'lib', "legion/extensions/#{relative}.rb")
            ::File.exist?(path) ? path : nil
          end

          def build_fix_prompt(source, error_class, backtraces)
            <<~PROMPT
              You are a Ruby debugging expert. A Legion extension runner is failing with the following error.

              **Error class**: #{error_class}

              **Backtrace**:
              #{backtraces.first(10).join("\n")}

              **Source code**:
              ```ruby
              #{source}
              ```

              Generate a minimal fix as a unified diff patch. Only change what is necessary to fix the error.
              Output ONLY the unified diff, no explanation. Start with --- and +++.
            PROMPT
          end

          def extract_patch(response)
            content = response.is_a?(Hash) ? (response[:content] || response[:text]) : response.to_s
            return nil if content.nil? || content.empty?

            lines = content.lines
            start = lines.index { |l| l.start_with?('---') }
            return nil unless start

            lines[start..].join
          end

          def apply_and_test(gem_dir, branch, source_file, patch)
            require 'open3'

            ::Dir.chdir(gem_dir) do
              Open3.capture3('git', 'checkout', '-b', branch)
              ::File.write("#{source_file}.patch", patch)
              _out, _err, status = Open3.capture3('git', 'apply', "#{source_file}.patch")
              ::FileUtils.rm_f("#{source_file}.patch")

              unless status.success?
                Open3.capture3('git', 'checkout', '-')
                Open3.capture3('git', 'branch', '-D', branch)
                return { specs_passed: false, output: 'Patch failed to apply' }
              end

              stdout, stderr, spec_status = Open3.capture3('bundle', 'exec', 'rspec', '--format', 'progress')
              output = (stdout + stderr).slice(0, 10_240)

              unless spec_status.success?
                Open3.capture3('git', 'checkout', '-')
                Open3.capture3('git', 'branch', '-D', branch)
              end

              { specs_passed: spec_status.success?, output: output }
            end
          rescue IOError, SystemCallError => e
            handle_exception(e, level: :warn, operation: :apply_and_test)
            { specs_passed: false, output: e.message }
          end

          def fix_records
            return unless local_data_connected?

            require 'legion/extensions/codegen/local_models/fix'
            Legion::Data::Model::Local::Codegen::Fix.on(database: local_data_connection)
          end

          def save_fix(gem_name:, branch:, patch:, specs_passed:, runner_class: nil, spec_output: nil)
            rows = fix_records
            return unless rows

            fix_id = SecureRandom.uuid
            inserted = rows.insert(fix_id: fix_id, gem_name: gem_name, runner_class: runner_class,
                                   branch: branch, patch: patch, status: 'pending',
                                   specs_passed: specs_passed, spec_output: spec_output&.slice(0, 10_240))
            fix_id if inserted
          rescue Sequel::Error, IOError, SystemCallError => e
            handle_exception(e, level: :warn, operation: :save_fix)
            nil
          end

          def update_fix_status(fix_id, new_status)
            rows = fix_records
            return { success: false, reason: :data_unavailable } unless rows

            updated = rows.where(fix_id: fix_id).update(status: new_status)
            if updated.positive?
              { success: true, fix_id: fix_id, status: new_status }
            else
              { success: false, reason: :not_found }
            end
          rescue Sequel::Error, IOError, SystemCallError => e
            handle_exception(e, level: :warn, operation: :update_fix_status)
            { success: false, reason: :error, message: e.message }
          end
        end
      end
    end
  end
end
