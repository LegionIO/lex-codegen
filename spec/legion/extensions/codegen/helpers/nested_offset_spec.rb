# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Codegen::Client, 'nested offset preservation' do
  subject(:client) { described_class.new }

  let(:deep_path) { 'spec/deep_nested_spec.rb' }
  let(:filler) { Array.new(196) { |n| "# filler #{n + 1}" } }
  let(:method_body) do
    [
      'def compose_input(context:)',
      '  if @parent && @feedback',
      '    data = context.merge(counterexample: @feedback)',
      '    if @external_feedback',
      '      data[:retained_checks] = @external_feedback[:retained_checks]',
      "      data[:revision_requirement] = 'Keep the retained checks.'",
      '    elsif @scope[:retain_checks]',
      '      data.merge!(@direct_record.fetch(:measures).slice(:retain, :repair))',
      "      data[:revision_requirement] = 'Keep every retained count.'",
      '    end',
      '    input = json_dump(data)',
      '    if input.bytesize <= @limits[:input_bytes]',
      '      @feedback_digest = @direct_grade',
      '      return input',
      '    end',
      '    # The limit stops this revision before admission.',
      '    return input if measured_interface?',
      '  end',
      '  json_dump(context)',
      'end',
      ''
    ]
  end
  let(:deep) { (filler + method_body).join("\n").freeze }
  let(:deep_sources) { { deep_path => deep }.freeze }

  it 'selects and replaces nested statements in a method starting far below line one' do
    first = client.statement_at(sources: deep_sources, path: deep_path, line: 201, nested: true)
    second = client.statement_at(sources: deep_sources, path: deep_path, line: 202, nested: true)
    expect(first).to include(success: true)
    expect(second).to include(success: true)
    expect(first.fetch(:region).slice(:first_line, :last_line)).to eq(first_line: 197, last_line: 216)
    expect(first.fetch(:statement)).to include(line: 201, text: 'data[:retained_checks] = @external_feedback[:retained_checks]')
    expect(second.fetch(:statement)).to include(line: 202)

    first_edit = client.edit_statement(
      sources: deep_sources, region: first.fetch(:region), statement_id: first.dig(:statement, :id),
      operation: 'replace', code: 'data[:retained_checks] = @external_feedback.fetch(:retained_checks, [])', nested: true
    )
    second_edit = client.edit_statement(
      sources: deep_sources, region: second.fetch(:region), statement_id: second.dig(:statement, :id),
      operation: 'replace', code: "data[:revision_requirement] = 'Keep the retained checks, once.'", nested: true
    )
    expect(first_edit).to include(success: true)
    expect(second_edit).to include(success: true)

    after_first = client.apply_proposal(sources: deep_sources, edits: [first_edit.fetch(:edit)]).fetch(:sources)
    reselected = client.statement_at(sources: after_first, path: deep_path, line: 202, nested: true)
    expect(reselected).to include(success: true)

    combined = client.edit_statement(
      sources: after_first, region: reselected.fetch(:region), statement_id: reselected.dig(:statement, :id),
      operation: 'replace', code: "data[:revision_requirement] = 'Keep the retained checks, once.'", nested: true
    )
    expect(combined).to include(success: true)
    final = client.apply_proposal(sources: after_first, edits: [combined.fetch(:edit)]).fetch(:sources).fetch(deep_path)
    lines = final.lines
    expect(lines[200].strip).to eq('data[:retained_checks] = @external_feedback.fetch(:retained_checks, [])')
    expect(lines[201].strip).to eq("data[:revision_requirement] = 'Keep the retained checks, once.'")
    expect(lines[198].strip).to eq('data = context.merge(counterexample: @feedback)')
    expect(lines[203].strip).to eq('data.merge!(@direct_record.fetch(:measures).slice(:retain, :repair))')
  end

  it 'rejects a nested edit with a tampered region instead of raising' do
    selected = client.statement_at(sources: deep_sources, path: deep_path, line: 201, nested: true)
    expect(selected).to include(success: true)

    tampered = selected.fetch(:region).merge(first_line: 1)
    result = client.edit_statement(
      sources: deep_sources, region: tampered, statement_id: selected.dig(:statement, :id),
      operation: 'replace', code: 'data[:retained_checks] = @external_feedback.fetch(:retained_checks, [])', nested: true
    )
    expect(result).to include(success: false)
    expect(result[:reason]).not_to be_nil
  end
end
