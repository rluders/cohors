---
title: Godot 4.8 headless import rewrites tracked .import files and imports website/public
author: Ricardo
date: 2026-12-14
branch: feat/m0-02-csharp-interop-probe
id: l-be46ad26
scope: repo
status: active
src: agent
touches:
  - README.md
  - docs/planning/execution/M0-foundation.md
  - docs/planning/execution/SEQUENCE.md
  - project.godot
---

## Watch out
- Running `godot --headless --editor --quit` on the pinned 4.8 .NET build rewrites 13 tracked `*.import` files (new 4.8 compress/mipmap keys) and creates `website/public/*.png.import`, because `website/` has no `.gdignore`.
- These changes are reimport noise, not task output. Revert them (`git checkout -- '*.import'`, delete the website imports) unless the task is about reimporting assets.

## Decided
- `RTSFramework.csproj` targets `net10.0` because GodotSharp 4.8.0 ships only `lib/net10.0` (checked in the nupkg). The host's system .NET 8 SDK cannot build it, so use a .NET 10 SDK.
