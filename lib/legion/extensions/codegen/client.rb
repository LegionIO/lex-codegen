# frozen_string_literal: true

require 'legion/extensions/codegen/helpers/statement_editor'
require 'legion/extensions/codegen/helpers/method_body_editor'

module Legion
  module Extensions
    module Codegen
      class Client
        include Legion::Extensions::Codegen::Helpers::StatementEditor
        include Legion::Extensions::Codegen::Helpers::MethodBodyEditor
        include Legion::Extensions::Codegen::Runners::Generate
        include Legion::Extensions::Codegen::Runners::Template
        include Legion::Extensions::Codegen::Runners::Validate
        include Legion::Extensions::Codegen::Runners::FromGap
        include Legion::Extensions::Codegen::Runners::ReviewHandler

        def initialize(base_path: ::Dir.pwd, **)
          @base_path = base_path
        end

        # Native settings resolution also works without the Host's gem registry.
        def segments(**) = %i[codegen]
      end
    end
  end
end
