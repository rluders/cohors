---
title: Godot .import files are committed in 4.8 format; website/ is outside the Godot project
author: Ricardo
date: 2026-12-14
branch: refactor/m0-12-monorepo-split
id: l-19c20cc9
scope: repo
status: active
replaces: l-be46ad26
src: agent
touches:
  - ".agents/skills/create-feature-slice/SKILL.md"
  - ".agents/skills/prepare-release-export/SKILL.md"
  - ".agents/skills/update-plugin-release/SKILL.md"
  - ".gitattributes"
  - ".github/workflows/godot-ci.yml"
  - AGENTS.md
  - CLAUDE.md
  - README.md
  - docs/STRUCTURE.md
  - docs/ci.md
---

## Decided
- M0-12 moved the Godot project into `godot/` and committed the 14 `.import` files in the format Godot 4.8 writes (new compress/mipmap keys). A headless import should no longer rewrite tracked `.import` files. If one changes, find out why before committing.
- `website/` is outside the Godot project now, so the editor no longer creates `website/public/*.import` and exports no longer pack `website/node_modules` JSON (the `.pck` went from 14.5 MB to 1.5 MB).
- `godot/RTSFramework.csproj` targets `net10.0` because GodotSharp 4.8.0 ships only `lib/net10.0`. The system .NET 8 SDK cannot build it.

## Watch out
- Godot 4.8 exits 0 when the .NET part of an export fails (for example a missing `RTSFramework.sln`). `tools/ci/godot-export.sh` checks the log for `ERROR:` lines; keep that check.
