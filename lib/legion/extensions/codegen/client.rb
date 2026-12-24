# frozen_string_literal: true

require 'legion/extensions/codegen/helpers/proposal'

module Legion
  module Extensions
    module Codegen
      class Client
        include Legion::Extensions::Codegen::Helpers::Proposal
        include Runners::Generate
        include Runners::Template
        include Runners::Validate
        include Runners::FromGap
        include Runners::ReviewHandler

        def initialize(base_path: ::Dir.pwd)
          @base_path = base_path
        end
      end
    end
  end
end
