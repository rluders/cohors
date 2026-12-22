# Changelog

All notable changes to Cohors are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Versioning policy (`0.x`, ADR-023)

Cohors uses [Semantic Versioning](https://semver.org/). Until `1.0.0`:

- A **minor** version (`0.N.0`) may contain breaking changes to the public surface (documented nodes,
  Resources, signals, `EventChannel`s, and the module registry APIs). Every breaking change is listed
  under **Changed** or **Removed** with what to do instead.
- A **patch** version (`0.N.P`) contains only fixes and backward-compatible additions.
- Anything not documented as public is internal and can change in any release. The public surface is
  listed in the [API reference](website/content/docs/reference/api/index.mdx), with the contracts C-01 to
  C-22 and events E-01 to E-10 it implements.
- **Deprecation window.** A public item planned for removal is listed under **Deprecated** with its
  replacement, and is not removed before the next minor release. A breaking change that could not be
  announced first is listed under **Removed** or **Changed**, marked **Breaking**.
- Serialized Resources (`.tres`) keep loading across patch releases; a minor release that changes a
  Resource's saved format says so under **Changed**.
- `plugin.cfg` is the source of truth for the version; a release tag is `v<version>`.
  `tools/release/check-version.sh` rejects a tag that disagrees with the files.

The release steps and the rollback path are in [docs/release.md](docs/release.md).

## [0.1.0] - Unreleased

First tagged release. Nothing was released before it, so there are no compatibility shims (ADR-027). Where the old `components/`, `managers/`, and `states/`
scripts live now is in the [migration notes](website/content/docs/reference/migration.mdx).

### Added

- The `addons/cohors` addon: core contracts, entities, and feature modules for 2D and 3D, with the C#
  simulation sources and the GDScript editor glue.
- A C++20 native extension (pathfinding, flow fields, spatial hash, steering) for Linux, Windows, and
  macOS; the C# implementations run when it cannot load.
- **Documentation (M7-03).** An [API reference](website/content/docs/reference/api/index.mdx) of every
  public GDScript and C# type with its contract and event IDs, and runnable
  [tutorials](website/content/docs/tutorials/index.mdx) for install, a first 2D or 3D scene, units,
  selection and orders, navigation, vision, and economy and production.
  `tests/gdscript/test_tutorials.gd` runs the tutorial code in 2D and 3D, and `tools/ci/check-docs.py`
  checks that the reference lists every public type and signal, names no type that does not exist, and that documentation links resolve.
- Release package `cohors-0.1.0.zip` and Windows, Linux, and macOS demo builds.
- A rolling **development build** (`dev` pre-release, `<version>-dev.<N>`) after every merge to `main`
  that changes the addon or the demos. See [docs/release.md](docs/release.md#two-channels).
- **Scale report (M7-05).** 5,000 and 10,000 units measured for the simulation tick and the 2D/3D
  MultiMesh presentation on the shared build VM (headless): tick p95 32.2 ms at 5k (budget 33.3 ms) and
  76.0 ms at 10k (report only). Frame cost, GC, and the reference hardware are not yet measured. Console
  support is **deferred**: no console export was validated.
  [Report](docs/performance/scale/README.md).
- **Build sidebar (#14).** `ConstructionSidebar`, a Command & Conquer style `Control`: queue a building,
  watch its progress, then place it with a ghost checked by `ConstructionBridge.preview()`; cancel with
  right click or Escape. See [Building placement and construction](website/content/docs/systems/construction.mdx).

- **StateMachine (#21).** A state can pass `StateData` with `state_transitioned`; `StateMachine` adds
  `get_current_state_name()` and `get_previous_state_name()`, matches state names case-insensitively in
  `transition_to` as in `get_state`, and no longer prints on every transition.

### Known gaps

- The editor plugin registers no node types yet (`plugin_types.gd` is empty).

Release:

- Desktop builds and macOS libraries are **not code signed and not notarized**. See
  [docs/release.md](docs/release.md#known-gaps).
