---
title: Getting started
description: What Cohors is today, what you need, and how to run it.
---

Cohors is an open-source framework for building real-time strategy games in Godot. It targets
Godot 4.8 .NET, desktop and consoles, and both 2D and 3D games.

> **Pre-release.** Cohors has no release yet. Until the first release (`0.1.0`) nothing is public and
> parts of `main` may still be replaced without backward compatibility. Read
> [Prototype status](./prototype-status.md) before relying on anything, and follow the
> [Roadmap](./roadmap.md) for what lands next.

## Requirements

- **Godot 4.8 .NET** (the .NET build, not the standard build). The C# tier makes the .NET build
  mandatory.
- **.NET 10 SDK** or newer.
- From milestone M2 on, a C++20 toolchain and CMake to build the native extension yourself (prebuilt
  binaries arrive with the first release).
- Desktop: Windows, Linux, or macOS. Browser and mobile are not supported.

## Run the demo

1. Clone the [repository](https://github.com/rluders/cohors).
2. Open `godot/project.godot` in Godot 4.8 .NET.
3. Run the project. It opens the demo launcher, a list of [feature demos](./demos.md) with a 2D and a 3D
   button each.

Want to see the framework in a playable RTS context first? Open the **[Cohors Game Demo](https://rluders.github.io/cohors-game-demo/)**.
It is a separate game showcase built around Cohors; the launcher above remains the place to inspect
individual framework features.

## Use it in your own project

Follow the [tutorials](./tutorials/index.mdx): [install the addon](./tutorials/install.mdx), then build a first 2D or 3D
scene, add units, select and order them, configure navigation and vision, and run a small economy. There is
no packaged release yet, so you copy the addon folder (`addons/cohors/`) from the repository; the package
will contain only that folder (no website, docs, or tooling). Do not add the whole repository to your
project. Until `0.1.0` every public type may change; the [changelog](/en/changelog) states what the `0.x`
versions promise.

## Try a development build

Every merge to `main` that changes the addon or the demos starts a build, and when it succeeds it
publishes a [development build](https://github.com/rluders/cohors/releases/tag/dev): the addon package
`cohors-<version>-dev.<N>.zip`, the three desktop demos, and `SHA256SUMS`. It replaces the previous
development build, is not tested by hand, may break at any time, and has no support or upgrade
guarantees; the desktop demos are unsigned. Use it to try a change before it is released.

1. Delete `addons/cohors/` from your Godot 4.8 .NET project, if it is there.
2. Unzip the package into the project root, build the C# assembly once, and enable *Cohors* under
   *Project > Project Settings > Plugins*. `addons/cohors/build-info.txt` names the version and
   commit you installed.

To go back to a stable version, once one is published: first download the package of the
[latest release](https://github.com/rluders/cohors/releases/latest), then delete `addons/cohors/`,
unzip the package into the project root (not into `addons/cohors/`), and rebuild the C# assembly.

## Where to go next

- [Tutorials](./tutorials/index.mdx) — build a prototype step by step, in 2D and 3D.
- [API reference](./reference/api/index.mdx) — every public class, Resource, signal, and event.
- [Architecture](./architecture/index.mdx) — how the framework is designed.
- [Demos](./demos.md) — the technical feature scenes and what each shows.
- [Cohors Game Demo](https://rluders.github.io/cohors-game-demo/) — a playable RTS showcase.
- [Roadmap](./roadmap.md) — milestones and current status.
- [Prototype status](./prototype-status.md) — what exists today and what replaces it.
