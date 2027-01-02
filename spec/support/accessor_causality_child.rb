# frozen_string_literal: true

require 'bundler/setup'
require 'legion/json'
require 'legion/settings'
require 'digest/sha2'

input = Legion::JSON.load($stdin.read)
requests = []
reply = input.fetch(:reply)

# The transport and output directory are fixture boundaries. Source loading,
# prompt construction, syntax checking, API validation and artifact writing are
# the actual FromGap implementation in a fresh interpreter.
module Legion
  module LLM
    VERSION = '0.16.61'
    class LLMError < StandardError; end

    module Helper
      def llm_connected? = true
    end
  end
end
Legion::LLM::Helper.define_method(:llm_chat) do |**arguments|
  requests << arguments
  raise 'native control dispatched more than once' unless requests.one?

  { message: { content: reply } }
end

$LOAD_PATH.unshift(File.join(input.fetch(:source_root), 'lib'))
require 'legion/extensions/codegen/runners/from_gap'
require 'legion/extensions/codegen/helpers/sibling_context'
require 'legion/extensions/codegen/helpers/sibling_validation'
runner = Legion::Extensions::Codegen::Runners::FromGap
output = input.fetch(:output_dir)
runner.define_singleton_method(:output_dir) { output }
result = runner.generate(gap: input.fetch(:gap), provider: 'control', model: 'fixed', maximum_attempts: 1, max_tokens: 2048)
methods = [Legion::Extensions::Codegen::Helpers::SiblingContext.instance_method(:defined_method_lines),
           Legion::Extensions::Codegen::Helpers::SiblingValidation.instance_method(:defined_method_names)]
sources = methods.to_h do |member|
  absolute = member.source_location.first
  [absolute.delete_prefix("#{input.fetch(:source_root)}/"), { path: absolute, sha256: Digest::SHA256.file(absolute).hexdigest }]
end
# Preserve the existing single-line snapshot framing; string contents stay escaped.
puts Legion::JSON.dump({ result: result, requests: requests, pid: Process.pid, sources: sources }).delete("\n")
