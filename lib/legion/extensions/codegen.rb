# frozen_string_literal: true

require 'securerandom'
require 'legion/settings/helper'
require 'legion/transport'
require 'legion/extensions/codegen/version'
require 'legion/extensions/codegen/settings'
require 'legion/extensions/codegen/helpers/constants'
require 'legion/extensions/codegen/helpers/template_engine'
require 'legion/extensions/codegen/helpers/spec_generator'
require 'legion/extensions/codegen/helpers/file_writer'
require 'legion/extensions/codegen/helpers/tier_classifier'
require 'legion/extensions/codegen/helpers/generated_registry'
require 'legion/extensions/codegen/runners/generate'
require 'legion/extensions/codegen/runners/template'
require 'legion/extensions/codegen/runners/validate'
require 'legion/extensions/codegen/runners/auto_fix'
require 'legion/extensions/codegen/runners/from_gap'
require 'legion/extensions/codegen/runners/review_handler'
require 'legion/extensions/codegen/client'

require 'legion/extensions/codegen/transport/exchanges/codegen'
require 'legion/extensions/codegen/transport/queues/gap_detected'
require 'legion/extensions/codegen/transport/queues/review_completed'
require 'legion/extensions/codegen/transport/messages/gap_detected'
require 'legion/extensions/codegen/transport/messages/code_review_requested'

require 'legion/extensions/codegen/actors/gap_subscriber'
require 'legion/extensions/codegen/actors/review_subscriber'

module Legion
  module Extensions
    module Codegen
      extend Legion::Extensions::Core if Legion::Extensions.const_defined? :Core, false
      extend Legion::Settings::Helper

      def self.remote_invocable?
        false
      end
    end
  end
end

Legion::Data::Local.register_migrations(
  name: :codegen,
  path: File.join(__dir__, 'codegen', 'local_migrations')
)
