# frozen_string_literal: true

require 'legion/extensions/codegen/helpers/generated_registry'

module Legion
  module Extensions
    module Codegen
      module Transport
        module Messages
          class CodeReviewRequested < Legion::Transport::Message
            def initialize(generation:, **)
              @generation = generation
              super(**)
            end

            def message
              {
                generation_id: @generation[:generation_id] || @generation[:id],
                gap:           { id: @generation[:gap_id], type: @generation[:gap_type] },
                runner_code:   @generation[:code],
                spec_code:     @generation[:spec_code],
                tier:          @generation[:tier],
                attempt:       @generation[:attempt_count] || 0
              }.merge(@generation.slice(*Legion::Extensions::Codegen::Helpers::GeneratedRegistry::IDENTITY_FIELDS))
            end

            # Preserve the native Message#publish argument contract for standalone
            # callers. A managed receipt must not become a fresh Eval request.
            def publish(options = @options)
              registry = Legion::Extensions::Codegen::Helpers::GeneratedRegistry
              if @generation[:id] && @generation[:generation_id] && @generation[:id] != @generation[:generation_id]
                return { success: false, reason: :identity_conflict, activated: false }
              end

              id = @generation[:generation_id] || @generation[:id]
              record = registry.get(id: id) || {}
              if registry.managed?(generation: @generation) || registry.managed?(generation: record)
                identity = registry.managed?(generation: record) ? record.slice(*registry::IDENTITY_FIELDS) : @generation.slice(*registry::IDENTITY_FIELDS)
                reason = registry.valid_identity?(generation: identity) ? :shared_construction_required : :unknown_identity
                reason = :identity_conflict unless @generation.slice(*registry::IDENTITY_FIELDS).all? { |key, value| identity[key] == value }
                return identity.merge(
                  success: false, reason: reason, generation_id: id, activated: false
                )
              end

              super
            end

            def routing_key
              'eval.code_review.requested'
            end
          end
        end
      end
    end
  end
end
