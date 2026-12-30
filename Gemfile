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
  # Ruby 4.1 previews need SQLite compiled against their own Ruby ABI.
  gem 'sqlite3', force_ruby_platform: RUBY_VERSION.start_with?('4.1.') && RUBY_PATCHLEVEL.negative?
end
