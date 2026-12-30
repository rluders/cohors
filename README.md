<div align="center">
  <img src="https://raw.githubusercontent.com/rluders/cohors/main/.github/hero.png" alt="COHORS — Real-Time Strategy Framework" width="100%">
  <h1>Cohors</h1>
  <p>A modular, open-source Real-Time Strategy framework for Godot 4.8 .NET — 2D and 3D.</p>
  <p>
    <a href="https://godotengine.org/"><img src="https://img.shields.io/badge/Godot-4.8_.NET-478CBF?logo=godotengine&logoColor=white" alt="Godot 4.8 .NET"></a>
    <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-2ea44f.svg" alt="MIT License"></a>
    <a href="https://github.com/rluders/cohors/actions/workflows/website-pages.yml"><img src="https://github.com/rluders/cohors/actions/workflows/website-pages.yml/badge.svg" alt="Website deployment"></a>
    <a href="https://github.com/rluders/cohors/issues"><img src="https://img.shields.io/github/issues/rluders/cohors?label=issues" alt="GitHub issues"></a>
    <a href="https://github.com/rluders/cohors"><img src="https://img.shields.io/github/stars/rluders/cohors?style=social" alt="GitHub stars"></a>
  </p>
  <p>
    <a href="https://rluders.github.io/cohors/"><strong>Explore the documentation →</strong></a>
    &nbsp;·&nbsp;
    <a href="https://rluders.github.io/cohors-game-demo/"><strong>Play the game demo →</strong></a>
    &nbsp;·&nbsp;
    <a href="#status">Status</a>
    &nbsp;·&nbsp;
    <a href="https://github.com/rluders/cohors/issues">Report an issue</a>
  </p>
</div>

> [!CAUTION]
> **Pre-release.** The first tagged release (`0.1.0`, [changelog](CHANGELOG.md), [release guide](docs/release.md)) is not published yet. Until then nothing is public and
> parts of `main` may still be replaced **without backward compatibility**. Try it through the tutorials;
> do not ship on it yet.

## What Cohors is

A framework of optional RTS modules — navigation, movement and formations, combat, vision, economy,
production, squads, and abilities — for Godot 4.8 .NET:

- **2D and 3D from day 0**: one simulation on a 2D plane, adapters for `Node2D` and `Node3D`.
- **Entity IDs everywhere**: Node-based heroes and thousands of simulated units share selection,
  commands, vision, and the minimap.
- **Three language tiers**: GDScript for editor and glue, C# for gameplay rules, C++20/GDExtension for
  the heavy kernels (pathfinding, flow fields, spatial hash, steering, grid vision).
- **Editor-first**: Resources, signals, and `EventChannel`s wired in the inspector; debug overlays.
- **Scale target**: 5,000–10,000 units, demonstrated with published benchmarks, not promised.
- **Platforms**: Windows, Linux, macOS, and consoles where the engine allows. No browser or mobile.

## Status

Milestones **M0 to M6** have delivered most of the foundation, navigation, movement and formations, the
fixed-tick simulation with 2D and 3D presentation, vision, and the combat, economy, production, squad,
and ability modules, with feature demos in 2D and 3D; a few tasks (for example the combat demo and
projectile presentation) are still open in [`SEQUENCE.md`](docs/planning/execution/SEQUENCE.md). **M7** (editor tools, documentation, release) is in progress. There
is no tagged release and no packaged addon yet; until `0.1.0` nothing is public and parts may still be
replaced. The ordered task list and what is blocked are in
[`docs/planning/execution/SEQUENCE.md`](docs/planning/execution/SEQUENCE.md); measured performance is in
[`docs/performance/`](docs/performance/baseline/README.md). Milestones are on
[GitHub](https://github.com/rluders/cohors/milestones).

## Try it

Requirements: Godot 4.8 .NET and the .NET 10 SDK. Clone the repository, build the C# assembly, then
open `godot/project.godot` and run the project:

```sh
dotnet build godot/Cohors.csproj                                               # net10.0
GODOT=$(command -v godot) tools/ci/run-tests.sh godot                               # GDScript + C# tests
```

Tests are described in [`docs/testing.md`](docs/testing.md); CI and the full local reproduction in
[`docs/ci.md`](docs/ci.md). `python3 tools/ci/check-docs.py` checks the API reference and the documentation links.

The project opens the demo launcher: one scene per feature, each in 2D and 3D (movement, navigation, crowd,
formation, presentation, base builder, combat and squads, and more). Pick a card to see what the demo shows and
how to drive it, then play its 2D or 3D scene; Esc in a demo opens the menu with Settings and Back to demos. See
[Demos](https://rluders.github.io/cohors/en/docs/demos) for the full list.

Want to see Cohors in a more game-like experience? **[Play the Cohors game demo](https://rluders.github.io/cohors-game-demo/)** — a separate playable showcase built around the framework. It complements the technical feature scenes in this repository; it is not the framework's demo launcher.

To use Cohors in your own project, follow the
[tutorials](https://rluders.github.io/cohors/en/docs/tutorials): install, first scene, units, selection and
orders, navigation, vision, and economy and production. See
[Prototype status](https://rluders.github.io/cohors/en/docs/prototype-status) for the parts that are still
prototype code.

<p align="center">
  <img src="website/content/docs/images/demo-launcher.webp" alt="The Cohors demo launcher: a page of demo cards with thumbnails, filters and a paginator" width="100%">
</p>

| Simulation 5k (3D): 5,000 units | Combat (3D) |
|---|---|
| <img src="website/content/docs/images/demo-simulation-3d.webp" alt="Simulation 5k in 3D with 5,000 units" width="100%"> | <img src="website/content/docs/images/demo-combat-3d.webp" alt="Combat demo in 3D" width="100%"> |

## Repository layout

| Path | Contents |
|---|---|
| `godot/` | the Godot project (development host): `project.godot`, C# project, export presets |
| `godot/addons/cohors/` | the framework addon — the only part that ships |
| `godot/demo/` | technical feature demo scenes (2D and 3D), not a game |
| `godot/tests/` | Godot-side tests (GDScript and C#), including the tutorial tests |
| `native/` | the C++20 core and the GDExtension adapter |
| `tools/ci/` | CI toolchain setup, import, and export scripts |
| `website/` | documentation site (Next.js + Fumadocs), published at <https://rluders.github.io/cohors/> |
| `docs/` | internal docs: [map](docs/README.md), [structure](docs/STRUCTURE.md), [planning](docs/planning/README.md) |
| `CHANGELOG.md` | [release notes and the `0.x` versioning policy](CHANGELOG.md) |

## Documentation

- **Users**: <https://rluders.github.io/cohors/> — getting started, [tutorials](website/content/docs/tutorials/index.mdx),
  [API reference](website/content/docs/reference/api/index.mdx), architecture, demos, roadmap. Versioning and
  changes: [`CHANGELOG.md`](CHANGELOG.md).
- **Game demo**: <https://rluders.github.io/cohors-game-demo/> — a playable showcase of Cohors in a game context.
- **Contributors**: [`docs/README.md`](docs/README.md) says which page owns which topic;
  decisions are in [ADRs](docs/planning/plan/08-architecture-decisions.md).

## Contributing

1. Pick a **Ready** task from [`SEQUENCE.md`](docs/planning/execution/SEQUENCE.md); each task is one
   GitHub issue and one pull request.
2. Follow the task's scope and acceptance criteria in `docs/planning/execution/M*.md` and the rules in
   [`AGENTS.md`](AGENTS.md).
3. Ship tests with the change, delete the prototype code it replaces, and update the matching demo
   scene and `website/content/docs/` page in the same PR.

Bug reports and ideas are welcome in [issues](https://github.com/rluders/cohors/issues). Prototype
bugs are usually closed by the task that replaces the prototype part.

## Code of Conduct

Please follow our [Code of Conduct](./CODE_OF_CONDUCT.md).

## License

MIT. By contributing, you agree that your contributions are licensed under the same license.
