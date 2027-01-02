# frozen_string_literal: true

require 'legion/settings'

module Legion
  module Extensions
    module Codegen
      def self.default_settings(**)
        # Import optional MCP-owned legacy controls as defaults. Explicit
        # extension settings win in the native defaults merge.
        threshold = Legion::Settings.dig(:codegen, :self_generate, :tier, :simple_max_occurrences)
        retries = Legion::Settings.dig(:codegen, :self_generate, :validation, :max_retries)
        {
          generation: { enabled: true, simple_max_occurrences: threshold.nil? ? 10 : threshold },
          review:     { enabled: true, max_retries: retries.nil? ? 2 : retries }
        }
      end
    end
  end
end
