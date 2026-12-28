# Testing

Cohors tests run headless with the pinned toolchain (ADR-015, ADR-021). One command runs every suite
locally and in CI:

```sh
GODOT=/path/to/Godot_v4.8-stable_mono tools/ci/run-tests.sh godot
```

It builds the C# assembly (Debug), runs the GDScript suites, runs the C# suites, and exits non-zero
if either fails. CI runs the same script and publishes a summary plus the `test-reports` artifact
(see [ci.md](ci.md)).

## Runners and versions

| Language | Runner | Version | Where |
|---|---|---|---|
| GDScript | GdUnit4 | 6.2.3 (vendored) | `godot/addons/gdUnit4/` — a test dependency, never shipped |
| C# | GdUnit4Net: `gdUnit4.test.adapter` + `gdUnit4.api` via `dotnet test` | 3.2.0 + 5.1.0-rc7 | `PackageReference`s in `godot/Cohors.csproj`, Debug configuration only |
| Engine / SDK | Godot .NET / .NET SDK | 4.8-stable / 10.0.405 | `tools/ci/setup-toolchain.sh` |

`gdUnit4.test.adapter` 3.2.0 is the first stable adapter for `net10.0`; it requires the pre-release
`gdUnit4.api` 5.1.0-rc7, as in the upstream example project. Move both to stable releases when
they exist.

## Layout

```text
godot/
├── tests/
│   ├── gdscript/test_*.gd        # GdUnit4 suites: `extends GdUnitTestSuite`, functions `test_*`
│   ├── csharp/*Test.cs           # GdUnit4Net suites: `[TestSuite]` classes, `[TestCase]` methods
│   └── editor/                   # scenes a check opens in a headless editor (not GdUnit4 suites)
├── .runsettings                  # GdUnit4Net settings for `dotnet test`
└── addons/gdUnit4/               # GDScript runner (vendored)
```

Planned folders (`tests/data/`, `tests/fixtures/`) appear with the tasks that need them.

- C# tests that create Godot objects need `[RequireGodotRuntime]`; pure logic tests run without the
  engine and are much faster.
- Free every node a test creates (`auto_free()` in GDScript, `AutoFree()` in C#).
- A C# suite that creates a C# `RefCounted` (a bridge or a C# Resource) adds
  `[Before] public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();` (#528). Without it, the .NET
  finalizer can free the last instance of a type, and its script with it, while the next `new` registers
  that script again on the main thread: the engine can deadlock there (godotengine/godot#87405), and the
  run hangs until VSTest's 10-minute timeout. `CSharpScriptPinsTest` fails when a suite misses the hook.
- Tests and the runner addon stay out of builds: `tests/**`, `addons/gdUnit4/**`, and the adapter's
  generated `gdunit4_testadapter_v5/` are removed from export (non-Debug) compilation and excluded by
  both export presets.

## Run one suite

```sh
cd godot
# GDScript (all suites in a folder, or one file)
"$GODOT" --headless --path . -s -d --remote-debug tcp://127.0.0.1:0 \
  res://addons/gdUnit4/bin/GdUnitCmdTool.gd --add res://tests/gdscript --ignoreHeadlessMode -c
# C#
GODOT_BIN="$GODOT" dotnet test Cohors.csproj --settings .runsettings
```

## Editor checks

Tool scripts run in the editor, where C# classes without `[Tool]` are placeholders whose methods do
not exist. GdUnit4 runs as a game, so it cannot see that. `tools/ci/check-area-scatter-editor.sh`
opens `tests/editor/area_scatter_check.tscn` in a headless editor and then runs it as a game, and fails
on a script error or when the two report different `AreaScatter3D` instance counts (#440):

```sh
GODOT=/path/to/Godot_v4.8-stable_mono tools/ci/check-area-scatter-editor.sh godot
```

`tools/ci/check-editor-scenes.sh` does the same for the debug dock (#476): it opens
`tests/editor/debug_dock_check.tscn` in a headless editor and as a game and checks every panel: the
editor must report the placeholder sources as "runs only in the game", the game must read them, and
both must read the tool-script sources. Then it opens the sandbox, movement and combat demo scenes in
a headless editor. Any script error or nonzero Godot exit fails it:

```sh
GODOT=/path/to/Godot_v4.8-stable_mono tools/ci/check-editor-scenes.sh godot
```

Reports: GDScript writes `godot/reports/` (JUnit XML and HTML), C# writes `godot/TestResults/` (TRX).
Both are ignored by git.
