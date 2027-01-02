# frozen_string_literal: true

return unless defined?(Legion::Extensions::Actors::Subscription)

module Legion
  module Extensions
    module Codegen
      module Actor
        class ReviewSubscriber < Legion::Extensions::Actors::Subscription
          QUEUE = Legion::Extensions::Codegen::Transport::Queues::ReviewCompleted if defined?(Legion::Extensions::Codegen::Transport::Queues::ReviewCompleted)

          use_runner true
          generate_task false
          check_subtask true

          def enabled? # rubocop:disable Legion/Extension/ActorEnabledSideEffects -- native settings read only
            settings[:review][:enabled] == true
          end

          def runner_class = Legion::Extensions::Codegen::Runners::ReviewHandler
          def runner_function = 'handle_verdict'
        end
      end
    end
  end
end
