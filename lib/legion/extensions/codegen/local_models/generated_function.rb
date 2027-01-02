# frozen_string_literal: true

require 'legion/data/helper'
require 'legion/data/local'

module Legion
  module Data
    module Model
      module Local
        module Codegen
          extend Legion::Data::Helper

          class GeneratedFunction < Sequel::Model(local_data_connection).Model(:generated_functions)
            include Legion::Logging::Helper
            extend Legion::Data::Model::Local
          end
        end
      end
    end
  end
end
