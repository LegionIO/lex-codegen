# lex-codegen

Code generation engine for LegionIO extensions. Scaffolds complete `lex-*` gem trees from scratch, renders individual ERB templates, validates existing extension structure, and generates companion RSpec files. Used by the `legion lex create` CLI command and by agentic swarm pipelines.

## Installation

Add to your Gemfile or gemspec:

```ruby
gem 'lex-codegen'
```

Or install directly:

```bash
gem install lex-codegen
```

## Usage

`FromGap.generate(gap:, **options)` and `ReviewHandler.handle_verdict(review:, **payload)`
retain their explicit input envelopes. When the envelope is nil or omitted, the
runners also accept the historical decoded event keywords (`gap_id`, `gap_type`,
`intent`, `occurrence_count`, `priority`, `metadata`, or `generation_id`, `verdict`,
`confidence`, `issues`, `scores`). An explicit envelope takes precedence.
Gap generation still accepts its existing inference options.

The gap and review subscriptions select the existing `codegen.gap_detected` and
`codegen.review_completed` queues through the native `queue` method, retaining
their original Codegen exchange bindings and Runner lifecycle. Producer messages
preserve the original generation/receipt identities; decoded gap priority/type
survive native envelope encoding. Decoded gap events only reconcile existing Developer work; they
never submit a request or call Construction/Results. Supply the original
`scope_ref`, `operation_id`, `input_ref`, `input_digest`, `receipt_ref` and
`receipt_digest` returned by Developer `Results.record`. These identify the
`technical_result` material, distinct from the operation's effect receipt.
Codegen reads `ProjectRequest.effect` and the immutable assignment, result and
candidate through `ProjectRequest.read_material` under the current native task
context. It verifies the completed effect's acknowledgement, declared result
output, exact material bytes/digests, candidate manifest and request lineage.
When Developer's optional LOCAL custody is installed (0.1.12 or later), its
`LocalProjectRequest.local_candidate?` selects `LocalProjectRequest.effect` and
`read_material` using that same native context. Fleet work keeps `ProjectRequest`.
A failed LOCAL read never retries through fleet custody; event fields cannot
supply an owner or task context.
A verified match retains `success: false, reason: :shared_construction_required`
and adds `action: :receipt_reconciled, activated: false` with the original
references and verified candidate identity.
This reports existing custody evidence; it does not execute Construction or return
`next`. Unknown identity and an unavailable optional Developer owner remain failures;
a skipped, uncertain or refused task never establishes a construction result.
The existing `CodeReviewRequested` producer also refuses to publish a fresh Eval
request for a managed receipt. Its negative result preserves the original refs;
standalone review publication keeps the native message API and routing.

`GeneratedRegistry.persist` retains these references in the existing named local
Data store and refuses managed persistence when that store is unavailable. An
installation requires `legion-data >= 1.11.13` for this named-model surface. An
event with only its original `generation_id` can read that binding; conflicting
supplied refs are refused. Candidate sources must match their complete manifest.

To migrate a historical row, its original owner calls the same `persist` helper
with the existing `id`, original Developer references, `source_path` within the
immutable candidate and `source_digest`. Both the candidate manifest and the
original registry file bytes must match that digest. A conditional update binds
only those refs, preserving the original path, name, status, counters and timestamps.
Missing source proof or a conflicting binding is refused; filenames and approved
status alone never establish a match. Managed reads do not increment usage.

Managed reviews record their verdict while retaining `success: false` and
`reason: :shared_construction_required`, with `action: :review_recorded` and
`activated: false`, without changing approval status, queuing a revision or loading
source. Managed rows never load on boot. Ambiguous decoded historical reviews are
held. Explicit standalone gap and review envelopes retain their independent
behavior; unbound historical rows still require owner reconciliation before a
managed delivery cutover. No live cutover is implied by these source changes.
Corrupt stored receipt identity raises through native exception handling; it
cannot fall back to standalone boot loading.

### Subscription defaults

Gap generation and review subscriptions are enabled by default. An operator can
independently retain the normal local-only execution location while disabling
either subscription with an explicit setting:

```yaml
extensions:
  codegen:
    generation:
      enabled: false
    review:
      enabled: false
```

The separate `codegen.self_generate.enabled` cycle belongs to MCP settings; it
does not change Codegen's local-only runner policy.
Codegen's generation threshold and standalone review retry limit now live at
`extensions.codegen.generation.simple_max_occurrences` (10) and
`extensions.codegen.review.max_retries` (2). Existing MCP-owned
`codegen.self_generate.tier.simple_max_occurrences` and
`codegen.self_generate.validation.max_retries` values are imported as defaults;
explicit extension settings win, including zero. Standalone Clients reuse the
same defaults without requiring a Host bootstrap. Validation results retain
their `valid` field and also return an explicit matching `success` status.

### Check an in-memory proposal

Pass a map of approved relative Ruby paths to source text and exact replacement
snippets. Each snippet must occur once in the original source. Overlapping
edits, new paths, syntax errors and comment-only changes fail the proposal.
The client returns a new source map without reading files, running the Ruby,
creating branches or publishing the result. A successful result still needs
independent review and behavioral testing.

```ruby
require 'legion/extensions/codegen'

proposal = Legion::Extensions::Codegen::Client.new.apply_proposal(
  sources: { 'lib/example.rb' => 'def double(n) = n + 2' },
  edits: [{ path: 'lib/example.rb', before: 'n + 2', after: 'n * 2' }]
)
proposal.fetch(:sources).fetch('lib/example.rb')
```

For a single edit rejected as `:ambiguous_edit`, call the local client's
`edit_regions(sources:, edits:, limit:)` with the same inputs. It counts
exact matches in the named file and offers the nearest unique enclosing
Ruby blocks or methods. `limit` caps the number of choices. Too many
matches, overlapping spans and unresolvable scopes return no choices.

The `regions` array is in source order. Each entry contains a local `id`,
the approved `path`, one-based `first_line`, `last_line` and `match_line`,
and the exact original `before` text. A successful lookup leaves the
proposal rejected. To try a revision, select one ID from that response
and submit its path and complete original text with the new `after` value
to `apply_proposal` against the same snapshot.

To limit a correction to one statement, pass that exact region to
`statement_regions(sources:, region:, limit:)`. It offers one-based file
lines and local IDs for complete single-line statements directly inside
the block. Keep the original source and chosen region together.

```ruby
rows = client.statement_regions(sources: sources, region: region, limit: limit).fetch(:statements)
choice = rows.find { |row| row[:id] == selected_id }
revision = client.edit_statement(sources: sources, region: region, statement_id: choice.fetch(:id),
                                 operation: 'insert_after', code: new_statement)
proposal = client.apply_proposal(sources: sources, edits: [revision.fetch(:edit)])
```

`replace` changes the selected line. `insert_after` adds a line with the
same indentation and line ending. The returned edit targets the complete
original block. Stale excerpts, extra statements, invalid syntax and changes
to how sibling statements parse fail the edit. This is a structural check.
The caller remains responsible for the approved scope and independent
behavioral review.

When an independent failure already identifies an approved file and
one-based line, use `client.statement_at(sources:, path:, line:)` directly.
It returns a single `statement` and its exact enclosing `region` for
`edit_statement`. Keep the region with the matching source snapshot.
Missing, ambiguous or partial statements return no selection. This lookup
does not record an attempt or imply a previous edit failed.

### Offer a method name change

When the location and public method names have already been checked,
`member_edits` offers one literal replacement per alternative. It leaves the
receiver, arguments, indentation and line endings intact. For example, a
caller can choose a method for one line inside a conditional.

```ruby
path = 'lib/report.rb'
sources = { path => "if ready\n  writer.print_row(row)\nend\n" }
client = Legion::Extensions::Codegen::Client.new
options = client.member_edits(sources: sources, path: path, line: 2,
                              names: %w[print_row write_row])
edit = options.fetch(:choices).fetch('write_row')
proposal = client.apply_proposal(sources: sources, edits: [edit])
```

Pass at least two distinct method names, including the current one. The
choices omit the current name. Each name starts with a lowercase ASCII
letter or underscore and may contain ASCII letters, digits and underscores,
with an optional final `?` or `!`.

The call must occupy one line and use a simple receiver and a dot.
Use parentheses or whitespace to separate arguments from the method name.
Repeated prefixes are fine if the full statement is unique in that file.
A duplicate statement, a block, a multiline argument or an invalid name
returns no choices.

The caller supplies the approved names and checks the result independently.
Codegen does not discover methods, execute code or write files. This local
lookup leaves `statement_at` and `edit_statement` unchanged.

### Replace an explicitly approved method body

The local client also supports a separate method-body grant. This does not
change `statement_at`, `edit_statement` or their single-line restrictions.
The caller must supply the approved path, complete source SHA-256 and this
exact `method_body` object:

```ruby
{ method: 'describe', first_line: 3, last_line: 6,
  region_sha256: approved_region_sha256, body_sha256: approved_body_sha256 }
```

`region_sha256` binds the complete native method excerpt, including its
original indentation and ending at the closing `end`. `body_sha256` binds
the actual Prism body bytes. Codegen requires a unique bare method name and
the exact span. It supports ordinary, nonempty, end-delimited methods;
empty, endless, ambiguous or incomplete body ranges are held.

```ruby
selected = client.method_body_at(
  sources: sources, path: path, source_sha256: approved_source_sha256,
  method_body: approved_method_body
)

edit = { path: path, before: selected.fetch(:before), after: replacement_method }
checked = client.edit_method_body(
  sources: sources, path: path, source_sha256: approved_source_sha256,
  method_body: approved_method_body, edit: edit
)
candidate = client.apply_proposal(sources: sources, edits: [checked.fetch(:edit)])
```

`replacement_method` is the complete replacement excerpt, not just its body.
The editor rechecks every binding and proves the original header, signature,
closing suffix and surrounding source bytes remain unchanged. A replacement
cannot escape into a sibling definition. The normal proposal syntax,
literal-anchor and no-change checks still apply. These operations neither
load nor write source; the caller retains responsibility for permissions,
behavioral assessment and any additional operation policy.

### Scaffold a complete extension

```ruby
require 'legion/extensions/codegen'

client = Legion::Extensions::Codegen::Client.new(base_path: '/path/to/output')

result = client.scaffold_extension(
  name:        'myextension',
  module_name: 'Myextension',
  description: 'Does something useful',
  helpers:     ['config'],
  runner_methods: [
    { name: 'run_job', params: ['job_id:'] },
    { name: 'check_status', params: ['job_id:', 'verbose: false'] }
  ]
)

result[:success]        # => true
result[:path]           # => '/path/to/output/lex-myextension'
result[:files_created]  # => 18
```

This writes a fully structured gem including gemspec, Gemfile, .rubocop.yml, GitHub Actions CI workflow, .rspec, .gitignore, LICENSE, version.rb, entry point, client, helpers, runners, and RSpec files for all of the above.

The client uses its configured `base_path` unless you supply a path on the
call. Bare parameter names become required keywords. A parameter such as
`verbose: false` keeps its default. The generated methods also accept extra
job metadata.

Scaffold success means the files were written. New runner and helper methods
raise `NotImplementedError` until implemented. Their specs exercise the
methods, so an untouched stub fails. Replace sample arguments and add an
expected result for the behavior being reviewed.

### Generate a single file

```ruby
result = client.generate_file(
  template_type: :runner,
  output_path:   '/tmp/myrunner.rb',
  variables: {
    module_name:          'Myextension',
    gem_name_underscored: 'myextension',
    runner_class:         'RunJob',
    methods: [{ name: 'run_job', params: ['job_id:'] }]
  }
)

result[:bytes]  # => number of bytes written
```

### Render a template to a string (without writing to disk)

```ruby
runner = Legion::Extensions::Codegen::Runners::Template

content = runner.render_template(
  template_type: :version,
  variables: { module_name: 'Myextension', gem_version: '0.1.0' }
)

puts content[:content]
# frozen_string_literal: true
# module Legion::Extensions::Myextension; VERSION = '0.1.0'; end
```

### List available templates

```ruby
runner.list_templates
# => { success: true, templates: [:gemspec, :gemfile, :rubocop, :ci, :rspec, :gitignore,
#                                  :license, :version, :entry_point, :spec_helper, :runner, :client] }
```

### Inspect required variables for a template

```ruby
runner.template_variables(template_type: :gemspec)
# => { success: true, template_type: :gemspec,
#      required_variables: [:gem_name, :module_name, :description, :author, :email,
#                           :ruby_version, :license, :extra_deps] }
```

### Validate an existing extension

```ruby
validator = Legion::Extensions::Codegen::Runners::Validate

# Check directory structure
validator.validate_structure(path: '/path/to/lex-myextension')
# => { valid: true, missing: [], present: ['Gemfile', '.rubocop.yml', ...] }

# Check rubocop config
validator.validate_rubocop_config(path: '/path/to/lex-myextension')
# => { valid: true, issues: [] }

# Check gemspec fields
validator.validate_gemspec(path: '/path/to/lex-myextension')
# => { valid: true, issues: [], path: '/path/to/lex-myextension/lex-myextension.gemspec' }
```

These checks are static. Codegen matches the entry point and version to the
gem and checks literal imports of its own files. Ruby's Prism parser reads
the gemspec for field assignments and MFA metadata without executing it.
The RuboCop check recognizes the shared `rubocop-legion` configuration and
legacy inline settings. Mind Growth separately checks review, executed
examples and lint before registration.

### Generate spec files directly

```ruby
spec_gen = Legion::Extensions::Codegen::Helpers::SpecGenerator.new

# Runner spec
puts spec_gen.generate_runner_spec(
  module_name:  'Myextension',
  runner_name:  'run_job',
  methods:      [{ name: 'run_job', params: ['job_id:'] }]
)

# Client spec
puts spec_gen.generate_client_spec(module_name: 'Myextension')

# Helper spec
puts spec_gen.generate_helper_spec(
  module_name:  'Myextension',
  helper_name:  'config',
  methods:      [{ name: 'load', params: [] }]
)
```

### Request code for a reviewed gap

The optional `Runners::FromGap` model operations use the host's native
`llm_chat` helper from `legion-llm` 0.16.61 or later. Each request logs
`action=gaia_llm_call`. To pin one native attempt, pass `provider:`, `instance:`,
`model:` and `maximum_attempts: 1` alongside the output budget. Codegen does not
infer routing constraints from the token count or from the stub context.
Without explicit constraints the host selects the route.
The host can start the LLM after loading Codegen. Older or stopped hosts
return `reason: :llm_unavailable`. Scaffolding, templates and validation still
work without the optional LLM.

`implement_stub(file_path:, context:)` reads an eligible Ruby file under
MCP's `codegen.self_generate.runner_method.output_dir` and returns the candidate in
`result[:code]`. It leaves the source file intact for the caller's review.
`generate_runner_method(gap:)` retains the runner and companion spec paths
in its result. The companion is one pending RSpec example until a reviewer
provides an input and an expected result. Empty model output returns
`reason: :llm_empty_response` before either file is written.

Pass `max_tokens: 65_536` to `generate(gap:)`, `generate_runner_method(gap:)`
or `implement_stub(file_path:, context:)` to request that output budget from
the native host. Codegen forwards the value unchanged and applies no aggregate
request or token cap. Omitting `max_tokens` leaves the host default unchanged;
the host and selected model still enforce their own limits. Complex gaps use
template scaffolding rather than a model request.

The separate `AutoFix` runner logs `action=gaia_llm_call` at the same level
immediately before a chat attempt. Its marker carries input byte and message
counts, with the numeric task ID when supplied. The marker omits source,
prompt text and backtraces. A skipped request produces no marker.

AutoFix uses the existing local SQLite store through `legion-data` 1.11.12
or later. A disconnected store stops patch work. Only a successful insert
returns a `fix_id`. A failed insert or listing reports
`reason: :persistence_failed`. Approval and rejection apply only to the
current store, including after reconnecting.

## Available Templates

| Template | Generates |
|----------|-----------|
| `gemspec` | `lex-name.gemspec` |
| `gemfile` | `Gemfile` with gemspec + test group |
| `rubocop` | `.rubocop.yml` with LegionIO defaults |
| `ci` | `.github/workflows/ci.yml` (calls shared reusable workflow) |
| `rspec` | `.rspec` with `--format documentation` |
| `gitignore` | `.gitignore` with standard Ruby entries |
| `license` | `LICENSE` (MIT) |
| `version` | `lib/legion/extensions/<name>/version.rb` |
| `entry_point` | `lib/legion/extensions/<name>.rb` |
| `spec_helper` | `spec/spec_helper.rb` loading the generated extension |
| `runner` | One runner module with stubbed methods |
| `client` | `Client` class including runner modules |

## Defaults

| Setting | Default |
|---------|---------|
| Ruby version | `3.4` |
| License | `MIT` |
| Author | `LegionIO contributors` |
| Email | `contributors@example.com` |
| Gem version | `0.1.0` |

## Development

```bash
bundle install
mkdir -p tmp
bundle exec rspec --format json --out tmp/rspec_results.json --format progress --out tmp/rspec_progress.txt
bundle exec rubocop -A
```

## License

MIT. See [LICENSE](LICENSE).
