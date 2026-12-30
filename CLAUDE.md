# lex-codegen

Code generation engine for LegionIO extensions. Scaffolds complete new LEX gems, renders individual ERB templates, validates extension structure/rubocop/gemspec, generates companion RSpec files, and provides LLM-powered automated repair via `AutoFix`. Used by `legion lex create` CLI and agentic swarm pipelines.

## Architecture

```
Legion::Extensions::Codegen
├── Runners/
│   ├── Generate       # scaffold_extension, generate_file
│   ├── Template       # list_templates, render_template, template_variables
│   ├── Validate       # validate_structure, validate_rubocop_config, validate_gemspec
│   └── AutoFix        # auto_fix (LLM-powered), approve_fix, reject_fix, list_fixes
├── Helpers/
│   ├── Constants      # All ERB template strings + defaults
│   ├── TemplateEngine # ERB renderer with isolated bindings
│   ├── SpecGenerator  # Builds RSpec source for runners/clients/helpers
│   └── FileWriter     # Writes rendered content to disk
└── Client             # Includes all runner modules
```

## Key Design Decisions

- All runners use `extend self` -- callable on the module directly without instantiation
- `TemplateEngine#binding_with` creates a fresh Object subcontext per render; ERB references variables as methods (no `@` prefix)
- `scaffold_extension` creates full directory tree: gemspec, Gemfile, rubocop, CI, rspec, license, version, entry point, spec_helper, client, helpers, runners + specs
- AutoFix requires `legion-llm`; creates git branch (`fix/<gem>-<timestamp>`), applies LLM-generated diff, runs rspec, persists result to `codegen_fixes` local table
- Template auto-detection: ERB when template contains `<%`/`%>`, otherwise Static
- 12 template types: gemspec, gemfile, rubocop, ci, rspec, gitignore, license, version, entry_point, spec_helper, runner, client
- Runtime dep: `erb` (stdlib). Optional: `legion-llm` (AutoFix)
