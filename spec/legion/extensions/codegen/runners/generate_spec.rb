# frozen_string_literal: true

require 'tmpdir'
require 'open3'
require 'rbconfig'

RSpec.describe Legion::Extensions::Codegen::Runners::Generate do
  subject(:runner) { described_class }

  let(:tmpdir) { Dir.mktmpdir('lex_codegen_generate_spec') }

  after { FileUtils.rm_rf(tmpdir) }

  describe '.scaffold_extension' do
    it 'responds to scaffold_extension' do
      expect(runner).to respond_to(:scaffold_extension)
    end

    it 'returns a hash with success key' do
      result = runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(result).to be_a(Hash)
      expect(result).to have_key(:success)
    end

    it 'returns success: true on valid input' do
      result = runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(result[:success]).to be true
    end

    it 'creates the extension directory' do
      runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(File.directory?(File.join(tmpdir, 'lex-wonder'))).to be true
    end

    it 'creates a self-contained project under the client root and passes the static checks' do
      client = Legion::Extensions::Codegen::Client.new(base_path: tmpdir)
      result = client.scaffold_extension(
        name: 'water-log', module_name: 'WaterLog', description: "Count a team's readings.",
        helpers: [{ name: 'counter', methods: [{ name: 'total', params: ['readings'] }] }],
        runner_methods: [{ name: 'count', params: ['readings', 'site: nil', '**'] }]
      )
      path = result.fetch(:path)
      expect(path).to eq(File.join(tmpdir, 'lex-water-log'))
      expect(client.validate_structure(path: path)).to include(valid: true, missing: [])
      expect(client.validate_gemspec(path: path)).to include(valid: true, issues: [])
      expect(client.validate_rubocop_config(path: path)).to eq(success: true, valid: true, issues: [])
      spec = File.read(File.join(path, 'lex-water-log.gemspec'))
      expect(spec).to include("spec.add_dependency 'legion-logging'")
      expect(spec).not_to include("spec.add_dependency 'legionio'")
      expect(File.read(File.join(path, '.gitignore'))).to include('Gemfile.lock', '*.gem')
      helper = File.read(File.join(path, 'lib/legion/extensions/water_log/helpers/counter.rb'))
      expect(helper).to include('def total(readings:, **)', 'raise NotImplementedError')
      tests = File.read(File.join(path, 'spec/legion/extensions/water_log/helpers/counter_spec.rb'))
      expect(tests).to include('helper.total(readings: nil)')
      Dir.glob(File.join(path, '**/*.rb')).each { |file| expect(Prism.parse_file(file)).to be_success }
    end

    it 'distinguishes a stub from an implemented keyword runner using a fixed local fixture' do
      result = runner.scaffold_extension(
        name: 'water-log', module_name: 'WaterLog', description: 'Count readings',
        runner_methods: [{ name: 'count', params: ['readings'] }], base_path: tmpdir
      )
      lib = File.join(result.fetch(:path), 'lib')
      file = File.join(lib, 'legion/extensions/water_log/runners/count.rb')
      code = File.read(file)
      expect(code).to include('def count(readings:, **)', 'raise NotImplementedError')

      # Only this hand-written fixture is loaded. Model responses stay outside the test.
      File.write(file, code.sub(/raise NotImplementedError.*/, '{ success: true, total: readings.size }'))
      command = <<~RUBY
        require 'legion/extensions/water_log'
        runner = Legion::Extensions::WaterLog::Runners::Count
        runner.log.debug('checking fixture logger')
        result = Legion::Extensions::WaterLog::Client.new.count(readings: [10, 30], task_id: 5)
        abort 'incorrect count' unless result == { success: true, total: 2 }
      RUBY
      env = { 'LEGION_DNS_BOOTSTRAP' => 'false', 'HOME' => tmpdir }
      _output, errors, status = Open3.capture3(env, RbConfig.ruby, '-I', lib, '-e', command)
      expect(status).to be_success, errors
    end

    it 'creates a Gemfile' do
      runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(File.exist?(File.join(tmpdir, 'lex-wonder', 'Gemfile'))).to be true
    end

    it 'creates a gemspec' do
      runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(File.exist?(File.join(tmpdir, 'lex-wonder', 'lex-wonder.gemspec'))).to be true
    end

    it 'creates a version file' do
      runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(File.exist?(File.join(tmpdir, 'lex-wonder', 'lib/legion/extensions/wonder/version.rb'))).to be true
    end

    it 'creates a spec_helper' do
      runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(File.exist?(File.join(tmpdir, 'lex-wonder', 'spec/spec_helper.rb'))).to be true
    end

    it 'reports files_created count' do
      result = runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir
      )
      expect(result[:files_created]).to be_positive
    end

    it 'generates runner files when runner_methods provided' do
      result = runner.scaffold_extension(
        name:           'wonder',
        module_name:    'Wonder',
        description:    'Test extension',
        base_path:      tmpdir,
        runner_methods: [{ name: 'detect_gaps', params: ['prior_results: {}'], returns: '{}' }]
      )
      expect(result[:success]).to be true
      expect(File.exist?(File.join(tmpdir, 'lex-wonder', 'lib/legion/extensions/wonder/runners/detect_gaps.rb'))).to be true
    end

    it 'generates helper files when helpers provided' do
      result = runner.scaffold_extension(
        name:        'wonder',
        module_name: 'Wonder',
        description: 'Test extension',
        base_path:   tmpdir,
        helpers:     [{ name: 'wonder_store', methods: [] }]
      )
      expect(result[:success]).to be true
      expect(File.exist?(File.join(tmpdir, 'lex-wonder', 'lib/legion/extensions/wonder/helpers/wonder_store.rb'))).to be true
    end
  end

  describe '.generate_file' do
    it 'responds to generate_file' do
      expect(runner).to respond_to(:generate_file)
    end

    it 'returns a hash with success key' do
      output = File.join(tmpdir, 'out.rb')
      result = runner.generate_file(
        template_type: :version,
        variables:     { module_name: 'Test', gem_version: '0.1.0' },
        output_path:   output
      )
      expect(result).to have_key(:success)
    end

    it 'writes the rendered file to disk' do
      output = File.join(tmpdir, 'version.rb')
      runner.generate_file(
        template_type: :version,
        variables:     { module_name: 'Test', gem_version: '0.1.0' },
        output_path:   output
      )
      content = File.read(output)
      expect(content).to include('Test')
      expect(content).to include('0.1.0')
    end

    it 'returns success: false for unknown template type' do
      output = File.join(tmpdir, 'bad.rb')
      result = runner.generate_file(
        template_type: :not_a_real_template,
        variables:     {},
        output_path:   output
      )
      expect(result[:success]).to be false
      expect(result[:error]).to be_a(String)
    end
  end
end
