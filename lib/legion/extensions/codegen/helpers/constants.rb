# frozen_string_literal: true

module Legion
  module Extensions
    module Codegen
      module Helpers
        module Constants
          TEMPLATE_TYPES = %i[gemspec gemfile rubocop ci rspec gitignore license version entry_point spec_helper runner client].freeze
          DEFAULT_RUBY_VERSION = '3.4'
          DEFAULT_LICENSE      = 'MIT'
          DEFAULT_AUTHOR       = 'LegionIO contributors'
          DEFAULT_EMAIL        = 'contributors@example.com'
          DEFAULT_GEM_VERSION  = '0.1.0'

          GEMSPEC_TEMPLATE = <<~ERB
            # frozen_string_literal: true

            require File.expand_path('lib/legion/extensions/<%= gem_name_underscored %>/version', __dir__)

            Gem::Specification.new do |spec|
              spec.name          = '<%= gem_name %>'
              spec.version       = Legion::Extensions::<%= module_name %>::VERSION
              spec.authors       = ['<%= author %>']
              spec.email         = ['<%= email %>']

              spec.summary       = 'Legion::Extensions::<%= module_name %>'
              spec.description   = <%= Legion::Extensions::Codegen::Helpers::TemplateEngine.ruby_string_literal(value: description) %>
              spec.homepage      = 'https://github.com/LegionIO/<%= gem_name %>'
              spec.license       = '<%= license %>'
              spec.required_ruby_version = '>= <%= ruby_version %>'

              spec.metadata['homepage_uri']          = spec.homepage
              spec.metadata['source_code_uri']       = 'https://github.com/LegionIO/<%= gem_name %>'
              spec.metadata['changelog_uri']         = 'https://github.com/LegionIO/<%= gem_name %>'
              spec.metadata['documentation_uri']     = 'https://github.com/LegionIO/<%= gem_name %>'
              spec.metadata['bug_tracker_uri']       = 'https://github.com/LegionIO/<%= gem_name %>/issues'
              spec.metadata['rubygems_mfa_required'] = 'true'

              spec.files = Dir.glob('{lib/**/*.rb,LICENSE}', base: __dir__)
              spec.require_paths = ['lib']

              spec.add_dependency 'legion-logging', '>= 1.5.0'
            <% extra_deps.each do |dep| -%>
              spec.add_dependency '<%= dep %>'
            <% end -%>

              spec.add_development_dependency 'rake'
              spec.add_development_dependency 'rspec', '~> 3.13'
              spec.add_development_dependency 'rspec_junit_formatter'
              spec.add_development_dependency 'rubocop', '~> 1.75'
              spec.add_development_dependency 'rubocop-rspec'
              spec.add_development_dependency 'simplecov'
            end
          ERB

          GEMFILE_TEMPLATE = <<~ERB
            # frozen_string_literal: true

            source 'https://rubygems.org'
            gemspec

            group :test do
              gem 'rake'
              gem 'rspec', '~> 3.13'
              gem 'rspec_junit_formatter'
              gem 'rubocop', '~> 1.75'
              gem 'rubocop-legion', '~> 0.1', require: false
              gem 'rubocop-rspec'
              gem 'simplecov'
            end
          ERB

          RUBOCOP_TEMPLATE = <<~ERB
            inherit_gem:
              rubocop-legion: config/lex.yml

            AllCops:
              TargetRubyVersion: <%= ruby_version %>

            # The client includes the runner's public instance methods.
            Style/ModuleFunction:
              EnforcedStyle: extend_self
          ERB

          CI_TEMPLATE = <<~ERB
            name: CI
            on: [push, pull_request]
            jobs:
              ci:
                uses: LegionIO/.github/.github/workflows/ci.yml@main
          ERB

          RSPEC_TEMPLATE = <<~ERB
            --format documentation
            --color
            --require spec_helper
          ERB

          GITIGNORE_TEMPLATE = <<~ERB
            /.bundle/
            /.yardoc
            /_yardoc/
            /coverage/
            /doc/
            /pkg/
            /spec/reports/
            /tmp/
            Gemfile.lock
            *.gem

            # rspec failure tracking
            .rspec_status
          ERB

          LICENSE_TEMPLATE = <<~ERB
            MIT License

            Copyright (c) 2024 <%= author %>

            Permission is hereby granted, free of charge, to any person obtaining a copy
            of this software and associated documentation files (the "Software"), to deal
            in the Software without restriction, including without limitation the rights
            to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
            copies of the Software, and to permit persons to whom the Software is
            furnished to do so, subject to the following conditions:

            The above copyright notice and this permission notice shall be included in all
            copies or substantial portions of the Software.

            THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
            IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
            FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
            AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
            LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
            OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
            SOFTWARE.
          ERB

          VERSION_TEMPLATE = <<~ERB
            # frozen_string_literal: true

            module Legion
              module Extensions
                module <%= module_name %>
                  VERSION = '<%= gem_version %>'
                end
              end
            end
          ERB

          ENTRY_POINT_TEMPLATE = <<~ERB
            # frozen_string_literal: true

            require 'securerandom'
            require 'legion/extensions/<%= gem_name_underscored %>/version'
            <% helpers.each do |h| -%>
            require 'legion/extensions/<%= gem_name_underscored %>/helpers/<%= h %>'
            <% end -%>
            <% runner_names.each do |r| -%>
            require 'legion/extensions/<%= gem_name_underscored %>/runners/<%= r %>'
            <% end -%>
            require 'legion/extensions/<%= gem_name_underscored %>/client'

            module Legion
              module Extensions
                module <%= module_name %>
                  extend Legion::Extensions::Core if Legion::Extensions.const_defined?(:Core, false)
                end
              end
            end
          ERB

          SPEC_HELPER_TEMPLATE = <<~ERB
            # frozen_string_literal: true

            require 'bundler/setup'
            require 'legion/extensions/<%= gem_name_underscored %>'

            RSpec.configure do |config|
              config.example_status_persistence_file_path = '.rspec_status'
              config.disable_monkey_patching!
              config.expect_with(:rspec) { |c| c.syntax = :expect }
            end
          ERB

          RUNNER_TEMPLATE = <<~ERB
            # frozen_string_literal: true

            require 'legion/logging'

            module Legion
              module Extensions
                module <%= module_name %>
                  module Runners
                    module <%= runner_class %>
                      include Legion::Logging::Helper

                      extend self
            <% methods.each do |m| -%>

                      def <%= m[:name] %>(<%= [*Legion::Extensions::Codegen::Helpers::TemplateEngine.keyword_parameters(params: m[:params]), '**'].join(', ') %>)
                        raise NotImplementedError, 'Implement <%= m[:name] %> before registration'
                      end
            <% end -%>
                    end
                  end
                end
              end
            end
          ERB

          CLIENT_TEMPLATE = <<~ERB
            # frozen_string_literal: true

            module Legion
              module Extensions
                module <%= module_name %>
                  class Client
            <% runner_names.each do |r| -%>
                    include Legion::Extensions::<%= module_name %>::Runners::<%= r.split('_').map(&:capitalize).join %>
            <% end -%>

                    def initialize(base_path: Dir.pwd)
                      @base_path = base_path
                    end
                  end
                end
              end
            end
          ERB

          TEMPLATE_MAP = {
            gemspec:     GEMSPEC_TEMPLATE,
            gemfile:     GEMFILE_TEMPLATE,
            rubocop:     RUBOCOP_TEMPLATE,
            ci:          CI_TEMPLATE,
            rspec:       RSPEC_TEMPLATE,
            gitignore:   GITIGNORE_TEMPLATE,
            license:     LICENSE_TEMPLATE,
            version:     VERSION_TEMPLATE,
            entry_point: ENTRY_POINT_TEMPLATE,
            spec_helper: SPEC_HELPER_TEMPLATE,
            runner:      RUNNER_TEMPLATE,
            client:      CLIENT_TEMPLATE
          }.freeze
        end
      end
    end
  end
end
