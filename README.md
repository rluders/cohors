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
    <a href="#status">Status</a>
    &nbsp;·&nbsp;
    <a href="https://github.com/rluders/cohors/issues">Report an issue</a>
  </p>
</div>

> [!CAUTION]
> **Pre-release.** Cohors has no release yet. The code on `main` is a GDScript prototype that is being
> replaced module by module, **without backward compatibility**, until the first release (`0.1.0`).
> Do not build on it yet.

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

Milestone **M0 (foundation)** is complete and **M0.5 (baseline)** is in progress: the engine is pinned to Godot 4.8 .NET, the C# project
builds, and CI runs GDScript and C# tests and exports desktop builds. The ordered task list, current status, and blocked items are in
[`docs/planning/execution/SEQUENCE.md`](docs/planning/execution/SEQUENCE.md). The performance baseline of the
prototype is in [`docs/performance/baseline/`](docs/performance/baseline/README.md). Milestones are on
[GitHub](https://github.com/rluders/cohors/milestones).

## Try it

Requirements: Godot 4.8 .NET and the .NET 10 SDK. Clone the repository, build the C# assembly, then
open `godot/project.godot` and run the project:

```sh
dotnet build godot/RTSFramework.csproj                                               # net10.0
GODOT=$(command -v godot) tools/ci/run-tests.sh godot                               # GDScript + C# tests
```

Tests are described in [`docs/testing.md`](docs/testing.md); CI and the full local reproduction in
[`docs/ci.md`](docs/ci.md).

Today it opens the prototype 3D scene; see
[Prototype status](https://rluders.github.io/cohors/en/docs/prototype-status) for what it contains and
what replaces each part.

## Repository layout

| Path | Contents |
|---|---|
| `godot/` | the Godot project (development host): `project.godot`, C# project, export presets |
| `godot/addons/cohors/` | the framework addon — the only part that ships |
| `godot/demo/` | technical feature demo scenes (2D and 3D), not a game |
| `godot/tests/` | Godot-side tests |
| `tools/ci/` | CI toolchain setup, import, and export scripts |
| `website/` | documentation site (Next.js + Fumadocs), published at <https://rluders.github.io/cohors/> |
| `docs/` | internal docs: [map](docs/README.md), [structure](docs/STRUCTURE.md), [planning](docs/planning/README.md) |

## Documentation

- **Users**: <https://rluders.github.io/cohors/> — getting started, architecture, demos, roadmap.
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
