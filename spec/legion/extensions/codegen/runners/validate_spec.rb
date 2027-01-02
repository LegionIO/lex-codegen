# frozen_string_literal: true

require 'tmpdir'

RSpec.describe Legion::Extensions::Codegen::Runners::Validate do
  subject(:runner) { described_class }

  let(:tmpdir) { Dir.mktmpdir('lex_codegen_validate_spec') }

  after { FileUtils.rm_rf(tmpdir) }

  describe '.validate_structure' do
    it 'responds to validate_structure' do
      expect(runner).to respond_to(:validate_structure)
    end

    it 'returns a hash with valid key' do
      result = runner.validate_structure(path: tmpdir)
      expect(result).to have_key(:valid)
    end

    it 'returns valid: false for empty directory' do
      result = runner.validate_structure(path: tmpdir)
      expect(result[:valid]).to be false
    end

    it 'returns missing files list' do
      result = runner.validate_structure(path: tmpdir)
      expect(result[:missing]).to be_an(Array)
      expect(result[:missing]).not_to be_empty
    end

    it 'returns valid: true when all required files exist' do
      File.write(File.join(tmpdir, 'Gemfile'), '# gemfile')
      File.write(File.join(tmpdir, 'lex-test.gemspec'), '# gemspec')
      File.write(File.join(tmpdir, '.rubocop.yml'), '# rubocop')
      FileUtils.mkdir_p(File.join(tmpdir, 'spec'))
      File.write(File.join(tmpdir, 'spec/spec_helper.rb'), '# spec_helper')
      FileUtils.mkdir_p(File.join(tmpdir, 'lib/legion/extensions'))
      File.write(File.join(tmpdir, 'lib/legion/extensions/test.rb'), '# entry')
      FileUtils.mkdir_p(File.join(tmpdir, 'lib/legion/extensions/test'))
      File.write(File.join(tmpdir, 'lib/legion/extensions/test/version.rb'), '# version')

      result = runner.validate_structure(path: tmpdir)
      expect(result[:valid]).to be true
    end

    it 'includes present files in response' do
      File.write(File.join(tmpdir, 'Gemfile'), '# gemfile')
      result = runner.validate_structure(path: tmpdir)
      expect(result[:present]).to include('Gemfile')
    end

    it 'reports a missing local import rather than accepting a different helper' do
      entry = File.join(tmpdir, 'lib/legion/extensions/sample.rb')
      FileUtils.mkdir_p(File.dirname(entry))
      File.write(File.join(tmpdir, 'lex-sample.gemspec'), '# fixture')
      File.write(entry, "require_relative 'sample/helpers/constants'\nrequire 'legion/extensions/sample/runners/check'\n")
      expect(runner.validate_structure(path: tmpdir)[:missing]).to include(
        'legion/extensions/sample/helpers/constants.rb', 'legion/extensions/sample/runners/check.rb'
      )
    end

    it 'matches the entry point and version to the gem, including nested extensions' do
      lib = File.join(tmpdir, 'lib/legion/extensions')
      FileUtils.mkdir_p(File.join(lib, 'weather'))
      File.write(File.join(tmpdir, 'lex-weather-daily.gemspec'), '# fixture')
      File.write(File.join(lib, 'weather/daily.rb'), '# entry')
      File.write(File.join(lib, 'weather/version.rb'), '# different extension')
      expect(runner.validate_structure(path: tmpdir)[:missing]).to include('lib/legion/extensions/<name>/version.rb')
      FileUtils.mkdir_p(File.join(lib, 'weather/daily'))
      File.write(File.join(lib, 'weather/daily/version.rb'), '# matching version')
      expect(runner.validate_structure(path: tmpdir)[:present]).to include('lib/legion/extensions/<name>.rb', 'lib/legion/extensions/<name>/version.rb')
    end
  end

  describe '.validate_rubocop_config' do
    it 'responds to validate_rubocop_config' do
      expect(runner).to respond_to(:validate_rubocop_config)
    end

    it 'returns valid: false when .rubocop.yml is missing' do
      result = runner.validate_rubocop_config(path: tmpdir)
      expect(result[:valid]).to be false
      expect(result[:issues]).to include('.rubocop.yml not found')
    end

    it 'returns valid: true for a complete rubocop config' do
      rubocop_content = <<~YAML
        AllCops:
          TargetRubyVersion: 3.4
          NewCops: enable
        Layout/LineLength:
          Max: 160
        Metrics/MethodLength:
          Max: 50
        Style/FrozenStringLiteralComment:
          Enabled: true
      YAML
      File.write(File.join(tmpdir, '.rubocop.yml'), rubocop_content)
      result = runner.validate_rubocop_config(path: tmpdir)
      expect(result[:valid]).to be true
      expect(result[:issues]).to be_empty
    end

    it 'reports missing rubocop keys' do
      File.write(File.join(tmpdir, '.rubocop.yml'), "AllCops:\n  TargetRubyVersion: 3.4\n")
      result = runner.validate_rubocop_config(path: tmpdir)
      expect(result[:issues]).not_to be_empty
    end

    it 'accepts the framework configuration and checks explicit overrides' do
      file = File.join(tmpdir, '.rubocop.yml')
      File.write(file, "inherit_gem:\n  rubocop-legion: config/lex.yml\n")
      expect(runner.validate_rubocop_config(path: tmpdir)).to eq(success: true, valid: true, issues: [])
      File.write(file, "AllCops:\n  TargetRubyVersion: 2.7\n", mode: 'a')
      expect(runner.validate_rubocop_config(path: tmpdir)[:valid]).to be(false)
    end
  end

  describe '.validate_gemspec' do
    it 'responds to validate_gemspec' do
      expect(runner).to respond_to(:validate_gemspec)
    end

    it 'returns valid: false when no gemspec exists' do
      result = runner.validate_gemspec(path: tmpdir)
      expect(result[:valid]).to be false
    end

    it 'returns valid: true for a complete gemspec' do
      gemspec = <<~RUBY
        Gem::Specification.new do |spec|
          spec.name     = 'lex-test'
          spec.version  = '0.1.0'
          spec.authors  = ['Esity']
          spec.email    = ['matthewdiverson@gmail.com']
          spec.summary  = 'Test'
          spec.description = 'A test gem'
          spec.homepage = 'https://example.com'
          spec.license  = 'MIT'
          spec.metadata['rubygems_mfa_required'] = 'true'
          spec.required_ruby_version = '>= 3.4'
        end
      RUBY
      File.write(File.join(tmpdir, 'lex-test.gemspec'), gemspec)
      result = runner.validate_gemspec(path: tmpdir)
      expect(result[:valid]).to be true
    end

    it 'reports missing gemspec fields' do
      File.write(File.join(tmpdir, 'lex-test.gemspec'), "Gem::Specification.new do |s|\n  s.name = 'test'\nend\n")
      result = runner.validate_gemspec(path: tmpdir)
      expect(result[:valid]).to be false
      expect(result[:issues]).not_to be_empty
    end

    it 'recognizes MFA metadata assigned as a literal hash' do
      file = File.join(tmpdir, 'lex-test.gemspec')
      File.write(file, "Gem::Specification.new { |s| s.metadata = { 'rubygems_mfa_required' => 'true' } }")
      expect(runner.validate_gemspec(path: tmpdir)[:issues]).not_to include('Missing rubygems_mfa_required metadata')
    end

    it 'rejects malformed Ruby and ignores field names in comments and strings without evaluating the gemspec' do
      file = File.join(tmpdir, 'lex-test.gemspec')
      File.write(file, "Gem::Specification.new do |spec|\n")
      expect(runner.validate_gemspec(path: tmpdir)).to include(valid: false, issues: ['Invalid gemspec syntax'])
      File.write(file, <<~RUBY)
        raise 'a validator must never run this file'
        Gem::Specification.new do |spec|
          # name version authors email summary description homepage license required_ruby_version
          spec.summary = 'rubygems_mfa_required version license'
          spec.metadata['rubygems_mfa_required'] = 'false'
        end
      RUBY
      issues = runner.validate_gemspec(path: tmpdir)[:issues]
      expect(issues).to include('Missing gemspec field: name', 'Missing gemspec field: version', 'Missing rubygems_mfa_required metadata')
      expect(issues).not_to include('Missing gemspec field: summary')
    end
  end
end
