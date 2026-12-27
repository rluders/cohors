# Cohors Agent Guidelines

Overwriting rules or local runes are at [AGENTS.local.md](AGENTS.local.md)

## Repository map

Cohors is a monorepo. Only `godot/` is a Godot project; nothing else is imported or exported (ADR-024):

- godot/: the Godot project (project.godot, Cohors.csproj, export presets, tests).
- godot/addons/cohors/: reusable framework addon — the only part that ships to users.
- godot/demo/: technical feature demo scenes (2D and 3D per feature), not a game.
- website/: Next.js/Fumadocs documentation website.
- docs/: internal engineering documentation, architecture, tutorials, and planning.
- tools/ci/: CI toolchain, import, and export scripts.

Godot paths in docs and plans (addons/, demo/, tests/, benchmarks/) are relative to godot/. The website is an independent Node workspace. See docs/STRUCTURE.md and docs/README.md (which page owns which topic).

## Workspace boundaries

- Keep reusable framework behavior in godot/addons/cohors/. Nothing the addon needs may live outside it.
- Keep demo scenes, scripts, and assets in godot/demo/<feature>/ and godot/demo/common/.
- Keep customer-facing published documentation in website/content/docs/. Never add website, docs, or tooling files under godot/.
- Keep internal architecture, planning, contributor notes, and engineering decisions in root docs/.
- Cross-workspace changes should update all affected consumers and docs; do not duplicate framework behavior in the demo.
- Preserve the feature-oriented addon layout. Planned C# and native directories follow ADR-024; do not create parallel architecture trees without an approved task.

## Godot / GDScript changes

- Follow .editorconfig: tabs for indentation, UTF-8, LF endings.
- Target the pinned engine: Godot 4.8 .NET (ADR-015). Do not use another minor version.
- Add types for public methods and exported values when practical; use @export, @onready, and @warning_ignore deliberately.
- Match existing naming: classes/resources PascalCase; methods/signals/variables snake_case; constants UPPER_SNAKE_CASE.
- Initialize and release nodes/resources explicitly. Disconnect dynamically attached signal handlers and avoid unnecessary autoload coupling.
- Reuse icons, UID, import, scene, resource, and shader assets already present. Do not delete or regenerate .uid/.import files without checking the diff.
- Nothing is public before 0.1.0 (ADR-027). Replace prototype code instead of preserving it: delete what a task replaces, update callers, demos, and docs in the same PR, and add no aliases, legacy flags, or deprecation warnings.

## C# and native changes

- Follow ADR-001 through ADR-027 and the task's declared tier.
- Keep the C++ domain core free of Godot types; Godot integration belongs in the GDExtension adapter.
- Cross language boundaries in batches, never once per entity per frame.
- Every tier migration needs equivalence tests and before/after benchmarks.
- Validate native builds against the pinned Godot minor version and supported platform toolchains.

## Validation

Run relevant workspace checks and report checks that could not run:

- Website: from website/, run npm ci, npm run typecheck, and npm run build.
- Godot framework/demo: run pinned editor headless import, relevant tests, and boot affected demo scenes.
- .NET: run the pinned Godot .NET build and managed tests once M0 creates the project.
- Native: run CMake/godot-cpp build, Catch2 tests, and equivalence tests once the scaffold exists.
- Export: validate named presets in export_presets.cfg using the pinned editor/templates.

The current CI workflows are not yet the complete target gates. Do not treat a successful legacy export as proof of the planned .NET/native/test matrix.

## Documentation

- Update docs/ for internal architecture, contributor guidance, and engineering decisions.
- Update website/content/docs/ (English and .pt-br.md) for user-facing setup, API, tutorials, and release documentation in the same PR that changes the behaviour.
- Keep docs/STRUCTURE.md, root README, website README, and task plans synchronized with actual repository structure. When two pages disagree, follow the precedence in docs/planning/README.md.
- Add concise examples and link to repository files rather than copying large code blocks.
- Add a CHANGELOG.md entry under `## [Unreleased]` (Added, Changed, Fixed, Deprecated or Removed) in the same PR for every change a user of the add-on can notice: new or changed public API, behaviour, editor tools, demos, docs pages, or a fixed bug. Start it with a bold one-line summary and the issue number, e.g. `- **Reveal an area to a team (#446).**`, then say what changed and what to do differently. Only test-, CI- or internal-only changes need no entry; say so in the PR.

## Workflow rules

- Search for existing patterns before inventing abstractions.
- Make surgical changes; do not rename or reorganize unrelated files.
- Pick work from docs/planning/execution/SEQUENCE.md (only Ready tasks); follow task scope, dependencies, and acceptance criteria in docs/planning/execution/M*.md; update the task's Status in SEQUENCE.md in the same PR.
- Use repeatable procedures under .agents/skills/ where applicable.
- Do not commit generated imports, local caches, build outputs, or website build output unless explicitly required.

<!-- trail:start -->
## Trail — repo context graph

This repo is indexed in `.trail/cache/`: small linked markdown nodes that explain each
system and carry exact file:line spans, kept in sync with the code through git.

For ANY task here — understanding how something works, finding where code lives,
or scoping a change — get context from the graph before grepping or opening
source files. Re-ask freely (it's cheap) and reuse literal identifiers you
already have (symbol, error string, file name) as the query. New to this repo?
Run `trail map` first — a token-budgeted orientation (dir clusters, hubs,
hotspots), no LLM, no key.

- Run `trail ask "<your question>" --source` → ranked nodes with the relevant
  code spans inlined (each hit's ≤8-line crux by default; `--full` for whole
  definitions when the crux isn't enough). Match the tool to the task shape:
  for understanding or editing, the top node IS the answer — cite its
  `covers:` file:line spans and edit straight from `--source`. For
  exhaustive tasks ("every occurrence / every caller of this pattern"), ranked
  results are top-N, not complete — run `trail grep "<literal>"` instead
  (exhaustive over indexed files, grouped by enclosing symbol), falling back
  to raw `grep -rn` only for unindexed files.
- `trail skeleton <file>` → every definition's signature + span, ~10× cheaper
  than reading the file; use it to skim an API surface.
- `trail callers <symbol>` gives precomputed, exact edges — who calls this.
  Add `--direction out` for what it calls, or `--depth N` to walk
  transitively for the full blast radius. For structural questions, skip
  ranking and use this directly.
- Or browse: `.trail/cache/INDEX.md` lists every node; follow the links.
- Monorepos and folders of multiple repos rank fairly across sub-projects —
  hits carry `[scope/]` labels naming which one they're from. Narrow with
  `trail ask "<task>" --in <scope>/` once you know where you're working.

If a returned span is truncated ("+N more lines"), open the file at that exact
range before finalizing. Only open source files when a node genuinely lacks a
needed detail, and then at the exact file:line the node points to — never
re-read whole files.

After big code changes, refresh the graph with `trail build` (deterministic,
no API key, $0).
<!-- trail:end -->
