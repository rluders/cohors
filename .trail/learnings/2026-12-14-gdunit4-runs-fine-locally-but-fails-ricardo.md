---
title: "GdUnit4 runs fine locally but fails in CI unless bin/ is unignored and the C# runtime starts headless"
author: Ricardo
date: 2026-12-14
branch: feat/m0-08-spatial-adapter
id: l-d815b5a0
scope: repo
status: active
src: agent
---

## Watch out
- The root `.gitignore` rule `bin/` also matched `godot/addons/gdUnit4/bin/`, where GdUnit4 keeps `GdUnitCmdTool.gd`. Tests passed locally because the files were on disk, but CI had none. `.gitignore` now has `!godot/addons/gdUnit4/bin/`. Vendored addons can have their own `bin/` folders, so check `git check-ignore` when adding one.
- GdUnit4Net (`dotnet test`) starts its own Godot runtime host without `--headless`. On a runner without a display it fails with "Unable to create DisplayServer". `godot/.runsettings` passes `<Parameters>--headless</Parameters>`.
- To reproduce CI, test a fresh `git clone` with `env -u DISPLAY -u WAYLAND_DISPLAY`. Testing the working tree hides untracked and ignored files.
- `gdUnit4.test.adapter` generates `godot/gdunit4_testadapter_v5/*.cs` during `dotnet test`. It must be excluded from non-Debug compilation, or the export build fails with CS0246.
