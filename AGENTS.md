# Cohors Agent Guidelines

Overwriting rules or local runes are at [AGENTS.local.md](AGENTS.local.md)

## Repository map

Cohors is a monorepo with three workspaces:

- addons/rts_framework/: reusable Godot framework addon/extension.
- demo/: technical feature demo scenes (2D and 3D per feature), not a game.
- website/: Next.js/Fumadocs documentation website.
- docs/: internal engineering documentation, architecture, tutorials, and planning.

The root project.godot loads the framework addon and demo. The website is an independent Node workspace. See docs/STRUCTURE.md and docs/README.md (which page owns which topic).

## Workspace boundaries

- Keep reusable framework behavior in addons/rts_framework/.
- Keep demo scenes, scripts, and assets in demo/<feature>/ and demo/common/.
- Keep customer-facing published documentation in website/content/docs/.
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

## Workflow rules

- Search for existing patterns before inventing abstractions.
- Make surgical changes; do not rename or reorganize unrelated files.
- Pick work from docs/planning/execution/SEQUENCE.md (only Ready tasks); follow task scope, dependencies, and acceptance criteria in docs/planning/execution/M*.md; update the task's Status in SEQUENCE.md in the same PR.
- Use repeatable procedures under .agents/skills/ where applicable.
- Do not commit generated imports, local caches, build outputs, or website build output unless explicitly required.
