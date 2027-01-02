# frozen_string_literal: true

module Legion
  module Extensions
    module Codegen
      module Transport
        module Messages
          class GapDetected < Legion::Transport::Message
            def message
              # These historical business fields are also native envelope keys.
              super.merge(@options.slice(:priority, :type))
            end

            def routing_key
              'codegen.gap.detected'
            end

            def exchange
              Legion::Extensions::Codegen::Transport::Exchanges::Codegen
            end
          end
        end
      end
    end
  end
end
