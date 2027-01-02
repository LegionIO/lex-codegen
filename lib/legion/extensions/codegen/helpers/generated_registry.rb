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

          extend self

          IDENTITY_FIELDS = %i[scope_ref operation_id input_ref input_digest receipt_ref receipt_digest candidate_ref candidate_digest source_path
                               source_digest].freeze

          def managed?(generation:, **)
            IDENTITY_FIELDS.any? { |key| generation.key?(key) }
          end

          # Only read the original operation. Delayed events never submit, construct,
          # observe or record a new Developer operation.
          def reconcile(generation:, **)
            unknown = { success: false, reason: :unknown_identity, activated: false }
            resolved = resolve_generation(generation: generation)
            return unknown.merge(reason: resolved[:reason]) unless resolved[:success]

            generation = resolved[:generation]
            return unknown unless valid_identity?(generation: generation)
            return unknown.merge(reason: :workflow_unavailable) unless defined?(Legion::Extensions::Developer::Helpers::ProjectRequest)

            owner = Legion::Extensions::Developer::Helpers::ProjectRequest
            context = Thread.current[:legion_context] || {}
            # Developer >= 0.1.12 optionally owns separate LOCAL custody. Use its
            # native context classification; a failed read never changes owners.
            if defined?(Legion::Extensions::Developer::Helpers::LocalProjectRequest) &&
               Legion::Extensions::Developer::Helpers::LocalProjectRequest.local_candidate?(task_context: context)
              owner = Legion::Extensions::Developer::Helpers::LocalProjectRequest
            end
            effect = owner.effect(scope_ref: generation[:scope_ref], operation_id: generation[:operation_id], task_context: context)
            return unknown unless effect[:success] == true && %i[completed refused].include?(effect[:state])

            receipt = effect[:receipt]
            return unknown unless receipt.is_a?(Hash)

            assignment = read_document(owner: owner, generation: generation, reference: generation[:input_ref],
                                       digest: generation[:input_digest], role: 'assignment', context: context)
            return unknown unless assignment_matches?(assignment: assignment, receipt: receipt, generation: generation)
            return unknown.merge(reason: :construction_refused) if effect[:state] == :refused

            result = read_result(owner: owner, generation: generation, assignment: assignment, receipt: receipt, context: context)
            return unknown unless result

            candidate_identity = result.slice(:candidate_ref, :candidate_digest)
            return unknown unless generation.slice(:candidate_ref, :candidate_digest).all? { |key, value| candidate_identity[key] == value }

            generation.slice(*IDENTITY_FIELDS).merge(candidate_identity).merge(
              success: false, reason: :shared_construction_required, action: :receipt_reconciled, activated: false
            )
          end

          def resolve_generation(generation:, **)
            return { success: true, generation: generation } unless generation.key?(:generation_id)

            record = get(id: generation[:generation_id])
            return { success: false, reason: :unknown_identity } unless record && managed?(generation: record)
            return { success: false, reason: :identity_conflict } unless generation.slice(*IDENTITY_FIELDS).all? { |key, value| record[key] == value }

            { success: true, generation: generation.merge(record.slice(*IDENTITY_FIELDS)) }
          end

          def valid_identity?(generation:, **)
            required = %i[scope_ref operation_id input_ref input_digest receipt_ref receipt_digest]
            required.all? { |key| reference?(value: generation[key]) } &&
              %i[input_digest receipt_digest].all? { |key| generation[key].match?(/\A[0-9a-f]{64}\z/) }
          end

          def assignment_matches?(assignment:, receipt:, generation:, **)
            payload = receipt[:payload]
            return false unless assignment.is_a?(Hash) && assignment[:schema] == 1 && payload.is_a?(Hash) && payload[:schema] == 1 &&
                                payload[:request].is_a?(Hash) && reference?(value: receipt[:reference]) &&
                                reference?(value: receipt[:digest]) && receipt[:digest].match?(/\A[0-9a-f]{64}\z/)

            assignment[:scope_ref] == generation[:scope_ref] && assignment[:operation_id] == generation[:operation_id] &&
              assignment[:effect_receipt_ref] == receipt[:reference] && payload[:action] == assignment[:action] &&
              payload[:destination] == assignment[:destination] &&
              payload[:input] == { reference: generation[:input_ref], digest: generation[:input_digest] } &&
              assignment.slice(:project_ref, :request_ref, :request_revision, :request_digest) ==
                payload[:request].slice(:project_ref, :request_ref, :request_revision, :request_digest)
          end

          def read_document(owner:, generation:, reference:, digest:, role:, context:, byte_length: nil, **)
            return unless reference?(value: reference) && digest.is_a?(String) && digest.match?(/\A[0-9a-f]{64}\z/)

            material = owner.read_material(scope_ref: generation[:scope_ref], operation_id: generation[:operation_id],
                                           reference: reference, digest: digest, role: role, task_context: context)
            bytes = material[:material]
            return unless material[:success] == true && bytes.is_a?(String) && Digest::SHA256.hexdigest(bytes) == digest
            return if byte_length && bytes.bytesize != byte_length

            json_load(bytes)
          rescue Legion::JSON::ParseError => e
            handle_exception(e, level: :warn, operation: :reconcile_receipt)
            nil
          end

          def read_result(owner:, generation:, assignment:, receipt:, context:, **)
            acknowledgement = receipt.dig(:payload, :observed_result)
            return unless result_acknowledged?(generation: generation, assignment: assignment, payload: receipt[:payload])

            result = read_document(owner: owner, generation: generation, reference: generation[:receipt_ref], digest: generation[:receipt_digest],
                                   role: 'result', context: context, byte_length: acknowledgement[:byte_length])
            return unless lineage_matches?(document: result, assignment: assignment) && result[:claim] == 'technical_result' &&
                          result[:outcome] == 'constructed' && result[:operation_id] == generation[:operation_id] &&
                          result.slice(:candidate_ref, :candidate_digest) == assignment.slice(:candidate_ref, :candidate_digest)

            candidate = read_document(owner: owner, generation: generation, reference: result[:candidate_ref], digest: result[:candidate_digest],
                                      role: 'candidate', context: context)
            return unless lineage_matches?(document: candidate, assignment: assignment) && candidate[:claim] == 'project_candidate' &&
                          reference?(value: candidate[:operation_id]) && candidate[:manifest].is_a?(Hash) &&
                          candidate[:manifest] == result[:candidate_manifest] && candidate_sources_match?(candidate: candidate, generation: generation)

            result
          end

          def candidate_sources_match?(candidate:, generation:, **)
            sources = candidate[:sources]
            manifest = candidate[:manifest]
            return false unless sources.is_a?(Hash) && sources.keys.sort == manifest.keys.sort
            return false unless sources.all? do |path, source|
              entry = manifest[path]
              source.is_a?(String) && entry.is_a?(Hash) && entry[:byte_length] == source.bytesize && entry[:sha256] == Digest::SHA256.hexdigest(source)
            end
            return true unless generation.key?(:source_path) || generation.key?(:source_digest)

            path = generation[:source_path]
            return false unless reference?(value: path)

            entry = manifest[path.to_sym] || manifest[path]
            entry && entry[:sha256] == generation[:source_digest]
          end

          def result_acknowledged?(generation:, assignment:, payload:, **)
            outputs = assignment[:outputs]
            slot = outputs[:result] if outputs.is_a?(Hash)
            acknowledgement = payload[:observed_result]
            effect = payload[:effect]
            assignment[:action] == 'result' && slot.is_a?(Hash) && slot[:role] == 'result' &&
              slot[:reference] == generation[:receipt_ref] && acknowledgement.is_a?(Hash) && acknowledgement[:success] == true &&
              acknowledgement[:reference] == generation[:receipt_ref] && acknowledgement[:digest] == generation[:receipt_digest] &&
              acknowledgement[:byte_length].is_a?(Integer) && acknowledgement[:byte_length].positive? &&
              effect.is_a?(Hash) && effect[:kind] == 'material' && effect[:identity] == generation[:receipt_ref]
          end

          def lineage_matches?(document:, assignment:, **)
            fields = %i[project_ref request_ref request_revision request_digest scope_ref]
            document.is_a?(Hash) && document[:schema] == 1 && fields.all? { |key| assignment.key?(key) && document[key] == assignment[key] }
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
            return result unless result[:action] == :receipt_reconciled
            return result.merge(success: false, reason: :unknown_verdict) unless %i[approve reject revise].include?(review[:verdict])

            updated = update_status(id: id, status: record[:status], review: review)
            return updated unless updated[:success]

            result.merge(action: :review_recorded, generation_id: id, verdict: review[:verdict], activated: false)
          end

          def persist(generation:, **)
            if generation[:id] && generation[:generation_id] && generation[:id] != generation[:generation_id]
              return { success: false,
                       reason:  :identity_conflict }
            end

            generation = generation.merge(id: generation[:id] || generation[:generation_id]).except(:generation_id)
            existing = get(id: generation[:id])
            managed = managed?(generation: generation) || (existing && managed?(generation: existing))
            rows = generation_records
            return persist_managed(generation: generation, existing: existing, rows: rows) if managed

            persist_record(generation: generation, rows: rows)
          end

          def persist_managed(generation:, existing:, rows:, **)
            return { success: false, reason: :invalid_generation, activated: false } unless reference?(value: generation[:id])
            return { success: false, reason: :data_unavailable, activated: false } unless rows

            reconciled = reconcile(generation: generation)
            return reconciled unless reconciled[:action] == :receipt_reconciled

            generation = generation.merge(reconciled.slice(*IDENTITY_FIELDS))
            if existing
              return existing if existing.slice(*IDENTITY_FIELDS) == generation.slice(*IDENTITY_FIELDS)
              return bind_historical(record: existing, generation: generation, rows: rows) unless managed?(generation: existing)

              return { success: false, reason: :identity_conflict }
            end
            return { success: false, reason: :data_unavailable, activated: false } unless local_data_connected?

            persist_record(generation: generation, rows: rows)
          end

          def persist_record(generation:, rows:, **)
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

            if rows
              rows.insert(record)
            else
              store[record[:id]] = decode(record: record)
            end

            decode(record: rows ? rows.where(id: record[:id]).first : record)
          end

          # The original owner must supply both the exact candidate path and source
          # digest. Neither a filename nor approval is a mapping by itself.
          def bind_historical(record:, generation:, rows:, **)
            digest = generation[:source_digest]
            return { success: false, reason: :identity_conflict } unless reference?(value: generation[:source_path]) &&
                                                                         digest.is_a?(String) && digest.match?(/\A[0-9a-f]{64}\z/)

            path = record[:file_path]
            return { success: false, reason: :source_unavailable } unless path.is_a?(String) && ::File.file?(path)

            source = ::File.binread(path)
            return { success: false, reason: :source_mismatch } unless Digest::SHA256.hexdigest(source) == digest
            return { success: false, reason: :data_unavailable, activated: false } unless local_data_connected?

            updates = { developer_identity: json_dump(generation.slice(*IDENTITY_FIELDS)) }
            original = record.slice(:id, :file_path, :name, :developer_identity)
            return { success: false, reason: :identity_conflict } unless rows.where(original).update(updates) == 1

            decode(record: rows.where(id: record[:id]).first)
          end

          def list(status: nil, **)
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

          def get(id:, **)
            if (rows = generation_records)
              record = rows.where(id: id).first
              decode(record: record) if record
            else
              store[id]
            end
          end

          def update_status(id:, status:, review: nil, **)
            record = get(id: id)
            return { success: false, reason: :not_found, activated: false } unless record

            managed = managed?(generation: record)
            rows = generation_records
            if managed
              return { success: false, reason: :data_unavailable, activated: false } unless rows

              result = reconcile(generation: record)
              return result unless result[:action] == :receipt_reconciled
              return result.merge(success: false, reason: :managed_effect_retired) unless review

              updates = { review_verdict: json_dump(review.slice(:verdict, :confidence, :issues, :scores)) }
            else
              updates = { status: status }
            end
            updates[:approved_at] = Time.now if status == 'approved' && !managed?(generation: record || {})

            return { success: false, reason: :data_unavailable, activated: false } if managed && !local_data_connected?

            if rows
              target = rows.where(id: id)
              target = target.where(developer_identity: record[:developer_identity]) if managed
              return { success: false, reason: :identity_conflict, activated: false } unless target.update(updates) == 1
            elsif store[id]
              store[id].merge!(updates)
            end
            { success: true, activated: false }
          end

          def record_usage(id:, **)
            record = get(id: id)
            return { success: false, reason: :managed_effect_retired, activated: false } if record && managed?(generation: record)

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

          def load_on_boot(**)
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

          def reset!(**)
            @store = {}
          end

          def store(**)
            @store ||= {}
          end

          def decode(record:, **)
            identity = json_load(record[:developer_identity] || '{}')
            raise TypeError, 'Stored Codegen receipt identity must be an object' unless identity.is_a?(Hash)
            raise TypeError, 'Stored Codegen receipt identity has unsupported fields' if (identity.keys - IDENTITY_FIELDS).any?

            record.merge(identity.slice(*IDENTITY_FIELDS))
          end

          def generation_records(**)
            return unless local_data_connected?

            require 'legion/extensions/codegen/local_models/generated_function'
            Legion::Data::Model::Local::Codegen::GeneratedFunction.on(database: local_data_connection)
          end

          private :bind_historical, :candidate_sources_match?, :resolve_generation, :persist_managed, :persist_record
        end
      end
    end
  end
end
