# frozen_string_literal: true

require 'digest'
require 'legion/logging/helper'
require 'legion/json'
require 'legion/data/helper'
require 'legion/data/local'

module Legion
  module Extensions
    module Codegen
      module Helpers
        module GeneratedRegistry
          include Legion::Data::Helper
          include Legion::Logging::Helper

          include Legion::JSON::Helper

          extend self # rubocop:disable Style/ModuleFunction -- Singleton entry points use the included native helpers.

          IDENTITY_FIELDS = %i[scope_ref operation_id input_ref input_digest receipt_ref receipt_digest].freeze

          def managed?(generation:, **)
            IDENTITY_FIELDS.any? { |key| generation.key?(key) }
          end

          # Only read the original operation. Delayed events never submit, construct,
          # observe or record a new Developer operation.
          def reconcile(generation:, **)
            unknown = { success: false, reason: :unknown_identity, activated: false }
            return unknown unless valid_identity?(generation: generation)
            return unknown.merge(reason: :workflow_unavailable) unless defined?(Legion::Extensions::Developer::Helpers::ProjectRequest)

            owner = Legion::Extensions::Developer::Helpers::ProjectRequest
            context = Thread.current[:legion_context] || {}
            effect = owner.effect(scope_ref: generation[:scope_ref], operation_id: generation[:operation_id], task_context: context)
            return unknown unless effect[:success] == true && %i[completed refused].include?(effect[:state])

            receipt = effect[:receipt]
            return unknown unless receipt_matches?(receipt: receipt, generation: generation)

            material = owner.read_material(scope_ref: generation[:scope_ref], operation_id: generation[:operation_id],
                                           reference: generation[:input_ref], digest: generation[:input_digest], role: 'assignment', task_context: context)
            return unknown unless material[:success] == true && material[:material].is_a?(String) &&
                                  Digest::SHA256.hexdigest(material[:material]) == generation[:input_digest]

            assignment = json_load(material[:material])
            return unknown unless assignment_matches?(assignment: assignment, receipt: receipt, generation: generation)

            unknown.merge(reason: :shared_construction_required, **generation.slice(*IDENTITY_FIELDS))
          end

          def valid_identity?(generation:, **)
            IDENTITY_FIELDS.all? { |key| reference?(value: generation[key]) } &&
              %i[input_digest receipt_digest].all? { |key| generation[key].match?(/\A[0-9a-f]{64}\z/) }
          end

          def receipt_matches?(receipt:, generation:, **)
            return false unless receipt.is_a?(Hash) && receipt[:reference] == generation[:receipt_ref] && receipt[:digest] == generation[:receipt_digest]

            payload = receipt[:payload]
            payload.is_a?(Hash) && payload[:schema] == 1 &&
              payload[:input] == { reference: generation[:input_ref], digest: generation[:input_digest] }
          end

          def assignment_matches?(assignment:, receipt:, generation:, **)
            payload = receipt[:payload]
            return false unless assignment.is_a?(Hash) && assignment[:schema] == 1 && payload[:request].is_a?(Hash)

            assignment[:scope_ref] == generation[:scope_ref] && assignment[:operation_id] == generation[:operation_id] &&
              assignment[:effect_receipt_ref] == receipt[:reference] && payload[:action] == assignment[:action] &&
              payload[:destination] == assignment[:destination] &&
              assignment.slice(:project_ref, :request_ref, :request_revision, :request_digest) ==
                payload[:request].slice(:project_ref, :request_ref, :request_revision, :request_digest)
          end

          def reference?(value:, **)
            value.is_a?(String) && value.valid_encoding? && value.bytesize.between?(1, 255) && !value.include?("\0")
          end

          def review(id:, review:, **)
            record = get(id: id)
            return { success: false, reason: :not_found, activated: false } unless record

            identity = record.slice(*IDENTITY_FIELDS)
            supplied = review.slice(*IDENTITY_FIELDS)
            return { success: false, reason: :identity_conflict, activated: false } unless supplied.all? { |key, value| identity[key] == value }

            result = reconcile(generation: record)
            return result unless result[:reason] == :shared_construction_required
            return result.merge(reason: :unknown_verdict) unless %i[approve reject revise].include?(review[:verdict])

            updated = update_status(id: id, status: record[:status], review: review)
            return updated unless updated[:success]

            result.merge(success: true, action: :review_recorded, generation_id: id, verdict: review[:verdict], activated: false)
          end

          def persist(generation:)
            existing = get(id: generation[:id])
            if managed?(generation: generation) || (existing && managed?(generation: existing))
              reconciled = reconcile(generation: generation)
              return reconciled unless reconciled[:reason] == :shared_construction_required

              if existing
                return existing if existing.slice(*IDENTITY_FIELDS) == generation.slice(*IDENTITY_FIELDS)

                return { success: false, reason: :identity_conflict }
              end
            end
            record = {
              id:                 generation[:id],
              gap_id:             generation[:gap_id],
              gap_type:           generation[:gap_type],
              tier:               generation[:tier],
              name:               generation[:name],
              file_path:          generation[:file_path],
              spec_path:          generation[:spec_path],
              status:             'pending',
              confidence:         generation[:confidence] || 0.0,
              attempt_count:      generation[:attempt_count] || 0,
              created_at:         Time.now,
              usage_count:        0,
              developer_identity: json_dump(generation.slice(*IDENTITY_FIELDS))
            }

            if (rows = generation_records)
              rows.insert(record)
            else
              store[record[:id]] = decode(record: record)
            end

            decode(record: record)
          end

          def list(status: nil)
            if (rows = generation_records)
              ds = rows
              ds = ds.where(status: status) if status
              ds.all.map { |record| decode(record: record) }
            else
              records = store.values
              records = records.select { |r| r[:status] == status } if status
              records
            end
          end

          def get(id:)
            if (rows = generation_records)
              record = rows.where(id: id).first
              decode(record: record) if record
            else
              store[id]
            end
          end

          def update_status(id:, status:, review: nil, **)
            record = get(id: id)
            if record && managed?(generation: record)
              result = reconcile(generation: record)
              return result unless result[:reason] == :shared_construction_required && review

              updates = { review_verdict: json_dump(review.slice(:verdict, :confidence, :issues, :scores)) }
            else
              updates = { status: status }
            end
            updates[:approved_at] = Time.now if status == 'approved' && !managed?(generation: record || {})

            if (rows = generation_records)
              return { success: false, reason: :not_found, activated: false } unless rows.where(id: id).update(updates) == 1
            elsif store[id]
              store[id].merge!(updates)
            end
            { success: true, activated: false }
          end

          def record_usage(id:)
            if (rows = generation_records)
              rows.where(id: id).update(
                usage_count:  Sequel.expr(:usage_count) + 1,
                last_used_at: Time.now
              )
            elsif store[id]
              store[id][:usage_count] = (store[id][:usage_count] || 0) + 1
              store[id][:last_used_at] = Time.now
            end
          end

          def load_on_boot
            approved = list(status: 'approved')
            loaded = 0

            approved.each do |record|
              next if managed?(generation: record)
              next unless record[:file_path] && ::File.exist?(record[:file_path])

              begin
                Kernel.load(record[:file_path])
                loaded += 1
              rescue StandardError => e
                handle_exception(e, level: :warn, operation: :load_on_boot, file_path: record[:file_path])
              end
            end

            loaded
          end

          def reset!
            @store = {}
          end

          def store
            @store ||= {}
          end

          def decode(record:, **)
            identity = json_load(record[:developer_identity] || '{}')
            record.merge(identity.slice(*IDENTITY_FIELDS))
          end

          def generation_records
            return unless local_data_connected?

            require 'legion/extensions/codegen/local_models/generated_function'
            Legion::Data::Model::Local::Codegen::GeneratedFunction.on(database: local_data_connection)
          end
        end
      end
    end
  end
end
