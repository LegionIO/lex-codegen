# Changelog

## [0.2.32] - 2027-01-01

### Fixed

- Select the existing historical gap/review queues with the native subscription `queue` method; preserve runner/lifecycle controls and bindings without creating another consumer.
- Preserve business priority/type and original managed identities through native producer serialization, including the original registry generation ID.
- Refuse a fresh Eval review publication for a managed receipt while retaining native standalone review publication.
- Keep managed review bookkeeping a negative `shared_construction_required` result so recording a verdict cannot become a completed construction or start a normal successor. Refuse corrupt stored identity before standalone loading.
- Use native Codegen defaults for standalone classification/review controls while importing existing MCP-owned settings as compatibility defaults. Keep explicit false/zero settings, fully qualified constants, native error reporting and explicit validation/list result status.
- Leave eligible tools and optional debate to the normal Legion LLM helper instead of forcing an empty tool set or per-request disablement. Provider/route/budget options retain their existing interface.
- Require the verified `legion-data >= 1.11.13` named-model surface for durable registry operations.
- Qualify standalone review publication against both direct and channel-based native transport APIs, including released `legion-transport 1.4.35`.

## [0.2.31] - 2027-01-01

### Fixed

- Resolve delayed managed generation IDs against their original durable receipt bindings, rejecting conflicting identity fields and changed candidate source manifests.
- Require the named local Data store for managed receipt persistence. Allow an original owner to bind a historical row only with an exact immutable candidate source path/digest and matching original file bytes, preserving all historical fields through a conditional update.
- Do not count managed receipt reads as generated-function usage or report a missing registry row as an updated status.

## [0.2.30] - 2027-01-01

### Fixed

- Reconcile existing Developer LOCAL result receipts through its optional LOCAL custody owner using the unchanged native task context. Preserve fleet custody and all assignment, result and candidate identity checks; a failed LOCAL read never retries through fleet custody.

## [0.2.29] - 2027-01-01

### Changed

- Default native gap-generation and review subscriptions on under `extensions.codegen.generation.enabled` and `extensions.codegen.review.enabled`; an explicit `false` retains the operator override. The MCP-owned `codegen.self_generate` cycle setting remains separate.

## [0.2.28] - 2027-01-01

### Fixed

- Reconcile Developer technical-result receipt references separately from operation effect receipts against the positive ef90834 producer schema. Verify assignment, result and candidate bytes, digests, acknowledgement, manifest and request lineage before accepting receipt reconciliation.
- Preserve original registry source identity on replay; refuse missing, uncertain, refused or mismatched construction evidence without constructing, activating or dispatching a successor.

## [0.2.27] - 2027-01-01

### Changed

- Dispatch historical subscriptions through their runners. Reconcile delayed managed events against the original Developer operation and immutable assignment/receipt, retaining the four input references and receipt identity in the existing registry.
- Use the current named local Data model for durable registry rows across reconnects.
- Record managed reviews without activation or retries and exclude managed rows from boot loading. Unknown or unavailable identity cannot trigger event generation or approval. Explicit standalone generation and review remain supported.


## [0.2.26] - 2027-01-01

### Added

- Accept decoded historical gap and review event keywords at the existing runners while preserving explicit gap/review envelopes and inference options. Subscriber migration and managed receipt reconciliation remain pending the Developer construction route.

## [0.2.25] - 2026-12-28

### Fixed

- Project bounded retry diagnostics into existing-file requests without altering the original target, issue or sibling context.
- Separate sibling declaration projection from returned-proposal validation and flatten captured accessor declarations before splitting their names.
- Keep statement selection and preservation checks intact without relying on a version-specific RuboCop directive.
- Compile SQLite from source on Ruby 4.1 previews to avoid incompatible prebuilt Ruby ABI binaries in CI.

## [0.2.24] - 2026-12-27

### Fixed

- Scope the statement editor's complexity directive to the edited method so the current shared RuboCop rules pass.

## [0.2.23] - 2026-12-26

### Fixed

- Nested statement preservation shares the region-relative offset with construction, bounds-checked against the excerpt. Out-of-excerpt targets return a failure hash instead of raising. Replacement bytes are kept literal through the block-form `sub` in both paths.

## [0.2.22] - 2026-12-25

### Fixed

- Forward explicit provider, instance, model and attempt constraints alongside the native gap and stub generation token budget. Unpinned calls still use the host's routing policy.

## [0.2.21] - 2026-12-25

### Fixed

- Preserve explicit `max_tokens` in native gap generation and stub implementation, including 65,536-token requests, instead of silently discarding the caller's output budget. Calls without the option retain the host default.

## [0.2.20] - 2026-12-25

### Added

- Opt-in nested statement selection and replacement for unique one-line statements in explicit `if` and `unless` branches, preserving the enclosing method and rejecting block or grammar-escaping edits.

## [0.2.19] - 2026-12-25

### Added

- Select and replace one explicitly approved method body through the local client, binding the complete source, method span, literal region and Prism body digests. Preserve the original signature, method delimiters and all surrounding bytes while allowing multiline body replacements.
- Reject stale, ambiguous, unsupported and escaping method edits without changing existing single-statement eligibility or loading proposed code.

## [0.2.18] - 2026-12-25

### Fixed

- Render plain gemspec descriptions with single quotes so native scaffolds pass the shared string-literal check. Preserve quotes, backslashes, interpolation text, control characters and Unicode as inert Ruby string values.

## [0.2.17] - 2026-12-24

### Added

- Let the local client offer method-name replacements for a single direct call at an approved line, including inside a conditional. Keep the receiver and arguments intact and reject ambiguous statements.

## [0.2.16] - 2026-12-24

### Fixed

- Persist AutoFix records through the current SQLite store. Require `legion-data` 1.11.12 or later for scoped local models. Report failed writes without issuing an ID, and distinguish a failed read from an empty store.
- Resolve AutoFix runner classes to the same snake_case paths used by Codegen. Split CamelCase names, acronyms and digit boundaries before lowercasing.
- Record each AutoFix chat attempt through Legion logging with message and input byte counts and the numeric task ID when present. Keep source and backtraces out of the call marker. Report original exceptions and propagate programming errors.

### Added

- Present a bounded set of exact Ruby block or method excerpts for one ambiguous in-memory edit. Require a separate selection and a unique original excerpt before applying a replacement.
- Allow a single statement inside a selected block to be replaced or followed by one new statement. Preserve the surrounding source and verify the remaining statements still parse the same way.
- Select a single statement directly from a verified failure location in an approved source map. Reject ambiguous blocks and partial lines.

## [0.2.15] - 2026-12-24

### Added

- Assemble non-overlapping replacements against an approved in-memory Ruby source map through the local client. Validate syntax with Prism and reject empty changes without writing or loading proposed code.

## [0.2.14] - 2026-12-23

### Fixed
- Submit the complete gap or stub prompt through the optional host's native `llm_chat` helper. Read canonical message content and legacy content replies in one call.
- Reject blank replies before writing files. Preserve the existing file checks and leave stub changes to the caller after review.
- Record model attempts and operational exceptions with the Legion logging helpers. Programming errors now reach the caller.
- Honor the client output directory and require only scaffold files that exist. Load native logging for standalone runners and align generated keyword arguments with their specs.
- Preserve quotes in gem descriptions. Validate entry points, local imports and gemspec assignments without loading proposed Ruby code.

### Changed
- Require `legion-logging` 1.5.0 or later for tagged logging and exception handling. Model operations use `legion-llm` 0.16.61 or later when available. Non-model operations retain a standalone bundle.
- Include the supplied category and runner name in scaffold and spec logs while preserving both keywords.
- Resolve model output under MCP's registered `codegen.self_generate.runner_method.output_dir`, including home-relative paths. Standalone templates and validation do not load MCP.
- Generate a pending companion example for a gap until a reviewer supplies a behavioral check. New scaffold methods raise `NotImplementedError` and the generated suite exercises them.
- Scaffolds use the shared LEX RuboCop configuration, generic author details and the native `legion-logging` dependency.

## [0.2.13] - 2026-03-30

### Changed
- update to rubocop-legion 0.1.7, resolve all offenses

## [0.2.12] - 2026-03-29

### Changed
- `Runners::FromGap.generate` accepts `**` to absorb extra task payload keys for task system compatibility
- `Actor::GapSubscriber` and `Actor::ReviewSubscriber` enable `check_subtask?` for workflow chain integration

## [0.2.11] - 2026-03-29

### Fixed
- `Actor::GapSubscriber#action`: persist generated result to `Helpers::GeneratedRegistry` after successful `FromGap.generate` call, mapping `generation_id` to the `:id` key expected by `persist`
- `Actor::GapSubscriber#query_corroboration`: use correct `text:` kwarg (not `query:`) in `Legion::Apollo.retrieve` call; handle both `entries:` and `results:` response keys for compatibility with all Apollo routing modes

## [0.2.10] - 2026-03-27

### Fixed
- Capture exception in `GeneratedRegistry#db_available?` rescue block (`rescue StandardError => e`) and log debug message to satisfy CI Rescue Logging lint

## [0.2.9] - 2026-03-27

### Fixed
- Replace all `Legion::Logging.*` direct calls with `log.*` helper calls across actors, runners, and helpers to satisfy CI Helper Migration lint check
- Fix `log` method in actors to return a null logger fallback instead of `nil` when `Legion::Logging` is undefined, so `log.warn` never raises `NoMethodError`
- Add private `log` method to `Runners::Generate`, `Runners::ReviewHandler`, and `Helpers::GeneratedRegistry` (all `extend self` / `module_function` modules)
- Update `RUNNER_TEMPLATE` in `Helpers::Constants` to use `log.debug` instead of `Legion::Logging.debug` in generated runner stubs

## [0.2.8] - 2026-03-27

### Fixed
- GapSubscriber and ReviewSubscriber: replace `log&.warn`/`log&.debug` in rescue blocks with `Legion::Logging.warn`/`Legion::Logging.debug` so the CI rescue-logging lint script matches the pattern correctly

## [0.2.7] - 2026-03-27

### Fixed
- GapSubscriber and ReviewSubscriber: added `runner_class` and `runner_function` overrides so `Subscription#prepare` can resolve the runner constant

## [0.2.6] - 2026-03-27

### Fixed
- Actors: `GapSubscriber` and `ReviewSubscriber` changed from modules to classes inheriting `Actors::Subscription`
- Actor files guarded with `return unless defined?` for standalone spec compatibility

## [0.2.5] - 2026-03-26

### Changed
- set remote_invocable? false for local dispatch

## [0.2.4] - 2026-03-26

### Security
- `implement_stub`: added `allowed_stub_path?` guard to constrain `file_path` to the configured output directory, reducing the risk of unintended LLM access to local files

## [0.2.3] - 2026-03-26

### Fixed
- `STUB_IMPLEMENTATION_INSTRUCTIONS`: clarified no-comments rule to explicitly exempt existing comments including `# frozen_string_literal: true`, preventing LLM from inadvertently stripping the frozen-string header
- `extract_code`: updated all four fence-matching regexes to use `\r?\n` instead of `\n`, correctly handling Windows (`\r\n`) line endings in LLM responses

## [0.2.2] - 2026-03-26

### Added
- `Runners::FromGap.implement_stub` — takes a stub file path and proposal context, calls LLM to fill in the implementation, returns generated code without writing to disk
- `STUB_IMPLEMENTATION_INSTRUCTIONS` constant with coding rules for LLM code generation
- Private helpers: `stub_implementation_prompt`, `extract_code` (markdown fence extraction)

## [0.2.1] - 2026-03-26

### Changed
- `Actor::GapSubscriber` now enforces `corroboration.min_agents` threshold before boosting gap priority (default 2)

### Added
- Expanded Apollo corroboration test coverage: boost values, cap at 1.0, unique provider counting, and edge cases (17 specs)

## [0.2.0] - 2026-03-26

### Added
- `Helpers::TierClassifier` for gap complexity classification (simple vs complex) based on occurrence count thresholds
- `Helpers::GeneratedRegistry` with `Legion::Data::Local` persistence for tracking generated functions with status, tier, confidence, and usage metrics
- `Runners::FromGap` with tiered code generation: routes simple gaps to runner method generation and complex gaps to full extension scaffolding via `Runners::Generate`
- `Runners::ReviewHandler` for validation verdict processing: approve, reject, retry (with max-retry guard), and park actions against `GeneratedRegistry`
- `Actor::GapSubscriber` AMQP subscription actor with Apollo corroboration for gap priority boosting before generation
- `Actor::ReviewSubscriber` AMQP subscription actor for routing review verdicts to `ReviewHandler`
- Transport layer: `Exchanges::Codegen`, `Queues::GapQueue`, `Queues::ReviewQueue`, `Messages::GenerateFromGap`, `Messages::ReviewResult`
- `Legion::Data::Local` migration for `generated_functions` table with status, gap, tier, confidence, attempt count, and usage columns

## [0.1.5] - 2026-03-26

### Added
- `Helpers::GeneratedRegistry` — in-memory (and optional `Legion::Data::Local` SQLite) registry for tracking generated functions: `persist`, `list`, `get`, `update_status`, `record_usage`, `load_on_boot`, `reset!`
- `local_migrations/20260326000001_create_generated_functions.rb` — Sequel migration for the `generated_functions` table with status/gap/tier/confidence/usage columns

## [0.1.4] - 2026-03-23

### Changed
- `AutoFix#auto_fix` passes `caller: { extension: 'lex-codegen', operation: 'auto_fix' }` and `intent: { capability: :reasoning }` to `Legion::LLM.chat` for attribution and model routing

## [0.1.3] - 2026-03-22

### Changed
- Add runtime dependencies: legion-cache, legion-crypt, legion-data, legion-json, legion-logging, legion-settings, legion-transport
- Replace Legion::Logging stub in spec_helper with real sub-gem requires
- Add Helpers::Lex stub to spec_helper for standalone spec runs
- Update auto_fix_spec to use hide_const for Legion::Data::Local unavailability contexts

## [0.1.2] - 2026-03-20

### Added
- `codegen_fixes` table migration for self-healing pipeline tracking
- `Runners::AutoFix` for LLM-powered automated extension repair with git branch creation and spec validation
- Migration registration via `Legion::Data::Local.register_migrations`

## [0.1.0] - 2026-03-13

### Added
- Initial release
