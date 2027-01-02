# frozen_string_literal: true

require 'legion/settings/helper'
require 'legion/extensions/codegen/settings'

module Legion
  module Extensions
    module Codegen
      module Helpers
        module TierClassifier
          include Legion::Settings::Helper

          extend self # rubocop:disable Style/ModuleFunction -- The singleton uses the included native settings helper.

          def classify(gap:, **)
            count = gap[:occurrence_count] || 0
            threshold = simple_max_occurrences

            count <= threshold ? :simple : :complex
          end

          def simple_max_occurrences(**)
            # A standalone Client has no Host defaults merge. Reuse the one
            # canonical defaults owner rather than inventing a second value.
            settings.fetch(:generation, {}).fetch(:simple_max_occurrences) do
              Legion::Extensions::Codegen.default_settings[:generation][:simple_max_occurrences]
            end
          end
        end
      end
    end
  end
end
