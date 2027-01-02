# frozen_string_literal: true

require 'legion/extensions/codegen/helpers/generated_registry'
require 'legion/settings/helper'
require 'legion/extensions/codegen/settings'

module Legion
  module Extensions
    module Codegen
      module Runners
        module ReviewHandler
          include Legion::Logging::Helper
          include Legion::Settings::Helper
          extend self

          def handle_verdict(review: nil, **payload)
            registry = Legion::Extensions::Codegen::Helpers::GeneratedRegistry
            event = review.nil?
            if event
              review = normalize_review_event(payload: payload).merge(payload.slice(*Legion::Extensions::Codegen::Helpers::GeneratedRegistry::IDENTITY_FIELDS))
            end
            generation_id = review[:generation_id]
            record = registry.get(id: generation_id)
            return { success: false, reason: :not_found, generation_id: generation_id } unless record

            return registry.review(id: generation_id, review: review) if registry.managed?(generation: record) || registry.managed?(generation: review)
            return { success: false, reason: :unknown_identity, generation_id: generation_id, activated: false } if event

            case review[:verdict]
            when :approve
              approve(record, review)
            when :reject
              park(record, 'rejected', review[:issues])
            when :revise
              handle_revise(record, review)
            else
              { success: false, reason: :unknown_verdict, verdict: review[:verdict] }
            end
          rescue ArgumentError, NameError, TypeError => e
            handle_exception(e, level: :error, handled: false, operation: :handle_verdict)
            raise
          rescue StandardError => e
            raise if event || registry.managed?(generation: record || review)

            handle_exception(e, level: :warn, operation: :handle_verdict)
            { success: false, reason: :handler_error, error: e.message }
          end

          private

          def normalize_review_event(payload:, **)
            {
              generation_id: payload[:generation_id],
              verdict:       payload[:verdict]&.to_sym,
              confidence:    payload[:confidence],
              issues:        payload[:issues] || [],
              scores:        payload[:scores] || {}
            }
          end

          def approve(record, review)
            Legion::Extensions::Codegen::Helpers::GeneratedRegistry.update_status(id: record[:id], status: 'approved')

            if defined?(Legion::MCP::Server) && record[:file_path] && File.exist?(record[:file_path])
              begin
                Kernel.load(record[:file_path])
              rescue StandardError => e
                handle_exception(e, level: :warn, operation: :approve)
              end
            end

            { success: true, action: :approved, generation_id: record[:id], confidence: review[:confidence] }
          end

          def park(record, reason, issues = nil)
            Legion::Extensions::Codegen::Helpers::GeneratedRegistry.update_status(id: record[:id], status: 'parked')
            { success: true, action: :parked, generation_id: record[:id], reason: reason, issues: issues }
          end

          def handle_revise(record, review)
            max_retries = settings.fetch(:review, {}).fetch(:max_retries) { Legion::Extensions::Codegen.default_settings[:review][:max_retries] }

            return park(record, 'max_retries_exceeded', review[:issues]) if (record[:attempt_count] || 0) >= max_retries

            Legion::Extensions::Codegen::Helpers::GeneratedRegistry.update_status(id: record[:id], status: 'pending')
            { success: true, action: :retry_queued, generation_id: record[:id], attempt: (record[:attempt_count] || 0) + 1 }
          end
        end
      end
    end
  end
end
