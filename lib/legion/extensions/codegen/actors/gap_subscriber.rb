# frozen_string_literal: true

return unless defined?(Legion::Extensions::Actors::Subscription)

module Legion
  module Extensions
    module Codegen
      module Actor
        class GapSubscriber < Legion::Extensions::Actors::Subscription
          QUEUE = Legion::Extensions::Codegen::Transport::Queues::GapDetected if defined?(Legion::Extensions::Codegen::Transport::Queues::GapDetected)

          use_runner true
          generate_task false
          check_subtask true

          def enabled? # rubocop:disable Legion/Extension/ActorEnabledSideEffects -- native settings read only
            settings[:generation][:enabled] == true
          end

          def runner_class = Legion::Extensions::Codegen::Runners::FromGap
          def runner_function = 'generate'
        end
      end
    end
  end
end
