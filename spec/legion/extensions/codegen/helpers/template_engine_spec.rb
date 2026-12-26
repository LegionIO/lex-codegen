# frozen_string_literal: true

require 'prism'
require 'rubocop'

RSpec.describe Legion::Extensions::Codegen::Helpers::TemplateEngine do
  subject(:engine) { described_class.new }

  describe '.keyword_parameters' do
    it 'uses keywords for bare names, retains defaults and forwards extra arguments only once' do
      params = ['name', 'score: 0', 'details:', '**opts']
      expect(described_class.keyword_parameters(params: params)).to eq(['name:', 'score: 0', 'details:'])
      expect(described_class.keyword_parameters(params: nil)).to eq([])
    end
  end

  describe '#render' do
    it 'renders safe gemspec descriptions accepted by the actual string literal cop' do
      variables = {
        gem_name: 'lex-description', gem_name_underscored: 'description', module_name: 'Description',
        author: 'LegionIO contributors', email: 'contributors@example.com', license: 'MIT',
        ruby_version: '3.4', extra_deps: []
      }
      interpolation_text = ['Literal #', '{raise("unexpected")} #', '@value #', '$value'].join
      descriptions = [
        '', 'Count readings', 'Count "north" readings', "Count a team's readings",
        'C:\readings\archive\\', interpolation_text,
        "Line one\nLine two\t\0", 'café', "'; abort('unexpected'); #"
      ]
      config = RuboCop::ConfigLoader.configuration_from_file(File.expand_path('../../../../../.rubocop.yml', __dir__))
      cops = [RuboCop::Cop::Style::StringLiterals, RuboCop::Cop::Lint::InterpolationCheck]
      team = RuboCop::Cop::Team.mobilize(cops, config, raise_error: true)

      descriptions.each do |description|
        literal = described_class.ruby_string_literal(value: description)
        parsed = Prism.parse(literal)
        expect(parsed).to be_success
        nodes = parsed.value.statements.body
        expect(nodes.size).to eq(1)
        expect(nodes.first).to be_a(Prism::StringNode)
        expect(nodes.first.unescaped.bytes).to eq(description.bytes)

        source = engine.render(:gemspec, variables.merge(description: description))
        expect(source).to include("spec.description   = #{literal}")
        processed = RuboCop::ProcessedSource.new(source, 3.4, 'lex-description.gemspec')
        expect(processed).to be_valid_syntax
        report = team.investigate(processed)
        expect(report.errors).to be_empty
        expect(report.offenses).to be_empty
      end
    end

    it 'renders a known template type' do
      result = engine.render(:gemfile)
      expect(result).to be_a(String)
      expect(result).to include('rubygems.org')
    end

    it 'renders version template with variables' do
      result = engine.render(:version, module_name: 'TestExt', gem_version: '1.2.3')
      expect(result).to include('TestExt')
      expect(result).to include('1.2.3')
    end

    it 'renders rubocop template with ruby version' do
      result = engine.render(:rubocop, ruby_version: '3.4')
      expect(result).to include('3.4')
      expect(result).to include('rubocop-legion: config/lex.yml')
    end

    it 'raises ArgumentError for unknown template type' do
      expect { engine.render(:nonexistent_template) }.to raise_error(ArgumentError, /Unknown template type/)
    end

    it 'renders license template with author substituted' do
      result = engine.render(:license, author: 'TestAuthor')
      expect(result).to include('TestAuthor')
    end
  end

  describe '#render_string' do
    it 'renders arbitrary ERB string with variables' do
      result = engine.render_string('Hello <%= name %>!', name: 'Legion')
      expect(result).to eq('Hello Legion!')
    end

    it 'handles templates with no variables' do
      result = engine.render_string('plain text')
      expect(result).to eq('plain text')
    end

    it 'handles trim mode for cleaner output' do
      template = "line one\n<% if false -%>\nskipped\n<% end -%>\nline two"
      result = engine.render_string(template)
      expect(result).to include('line one')
      expect(result).to include('line two')
      expect(result).not_to include('skipped')
    end

    it 'renders arrays via iteration' do
      template = "<% items.each do |i| -%>\n<%= i %>\n<% end -%>"
      result = engine.render_string(template, items: %w[alpha beta gamma])
      expect(result).to include('alpha')
      expect(result).to include('beta')
      expect(result).to include('gamma')
    end
  end
end
