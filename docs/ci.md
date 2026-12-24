# Continuous integration

CI proves that a clean checkout builds the C# assembly, imports the Godot project (`godot/`, ADR-024)
headless, runs the GDScript and C# test suites, and exports the Windows and Linux desktop presets on the pinned
toolchain (ADR-015). It runs on every pull request to
`main` and on every push to `main`.

## Layout

| File | Role |
|---|---|
| [`.github/workflows/godot-ci.yml`](../.github/workflows/godot-ci.yml) | One job: install toolchain → `dotnet build` → legacy-wiring gate → headless import → clean-install import → tests (GdUnit4 and GdUnit4Net) → module validation → test summary and `test-reports` artifact → export Linux and Windows → check the exported launcher discovers every demo → upload `build-Linux` and `build-Windows` artifacts. |
| [`tools/ci/setup-toolchain.sh`](../tools/ci/setup-toolchain.sh) | Downloads and installs the Godot 4.8-stable .NET editor, its .NET export templates, and the .NET SDK 10.0.405. Every archive is checked against a pinned SHA-256 (Godot, from ADR-015) or SHA-512 (.NET, from Microsoft's release metadata) on every run, cached or not. |
| [`tools/ci/godot-import.sh`](../tools/ci/godot-import.sh) | Runs `godot --headless --import` and fails on a non-zero exit code or on any `ERROR:`, `SCRIPT ERROR:`, or `USER ERROR:` line. |
| [`tools/ci/clean-import-check.sh`](../tools/ci/clean-import-check.sh) | Packs the committed addon (`git archive` of `HEAD`, no native binaries, so the C# kernels run) into an empty project and runs the release [clean-install check](release.md) on it: Release C# build, headless import, demo boot, failing on any error line. The project import above reuses `godot/.godot/`; a fresh project parses the editor plugin's scripts before the C# global classes are registered, so a GDScript reachable from `plugin.gd` that is typed with a `[GlobalClass]` C# type fails only here (#371). |
| [`tools/ci/run-tests.sh`](../tools/ci/run-tests.sh) | Builds Debug, runs the GDScript suites (GdUnit4) and the C# suites (GdUnit4Net via `dotnet test`), and fails if either fails. See [testing.md](testing.md). |
| [`tools/ci/check-legacy-patterns.sh`](../tools/ci/check-legacy-patterns.sh) | Fails when `addons/cohors` or `demo` code uses `call_group` dispatch or references the deleted `Signals` autoload (M1-11), or has a `NavigationAgent2D` / `NavigationAgent3D` node or code (M3-09; the benchmark-only baseline actor is outside the checked folders); cross-module wiring goes through `EventChannel` and `EntityId`. |
| [`tools/ci/godot-export.sh`](../tools/ci/godot-export.sh) | Exports one preset and fails on a non-zero exit code or any error line. Godot can exit 0 when the .NET part of an export fails (for example without `RTSFramework.sln`), so the log is checked. |
| [`tools/ci/check-exported-demos.sh`](../tools/ci/check-exported-demos.sh) | Runs `check-exported-demos.gd` inside an exported `.pck` (`--main-pack`) and fails unless `DemoCatalog.discover()` finds one entry per `demo/<feature>/demo_entry.tres` and every listed scene. The export turns the `.tres` into remapped binary resources, so this proves discovery works outside the editor (#300). |
| [`.github/workflows/website-pages.yml`](../.github/workflows/website-pages.yml) | Builds and deploys the documentation website (separate from the Godot gate). |

The job fails when the toolchain checksum does not match, when `dotnet build` fails, when the import
or an export reports an error, when a test fails, or when an export does not produce its binary, `.pck`, and .NET data
folder.

**Caching.** The downloaded archives are cached under a key built from the engine version, the
template version, the SDK version, and the hash of `setup-toolchain.sh`, so changing a pin starts a
cold run. NuGet packages are cached by SDK version and the `godot/**/*.csproj` hash.

**Changing the pin.** Update the versions and checksums in `setup-toolchain.sh`, the cache key in
`godot-ci.yml`, and ADR-015 together, in one PR.

## Reproduce locally (Linux x86_64)

```sh
# Install the pinned toolchain into your home directory (or set TOOLCHAIN_CACHE, TOOLCHAIN_DIR,
# and GODOT_TEMPLATES to keep it elsewhere). It prints the GODOT and DOTNET_ROOT paths.
tools/ci/setup-toolchain.sh
export GODOT=~/.local/cohors-toolchain/godot/Godot_v4.8-stable_mono_linux_x86_64/Godot_v4.8-stable_mono_linux.x86_64
export DOTNET_ROOT=~/.local/cohors-toolchain/dotnet PATH=~/.local/cohors-toolchain/dotnet:$PATH

dotnet build godot/RTSFramework.csproj
tools/ci/godot-import.sh godot
tools/ci/clean-import-check.sh godot  # imports committed HEAD into an empty project
tools/ci/run-tests.sh godot
tools/ci/godot-export.sh Linux build/linux/game.x86_64 godot      # writes godot/build/linux/
tools/ci/godot-export.sh Windows build/windows/game.exe godot
tools/ci/check-exported-demos.sh godot/build/linux/game.pck godot
```

With an editor and SDK already installed, skip the setup script and point `GODOT` at your pinned
Godot 4.8 .NET editor. The `.import` files are committed in the Godot 4.8 format (M0-12), so a headless
import should leave them unchanged; if one changes, check why before committing it.

## Not covered yet

Consoles and code signing. Release tagging, the macOS export, and the package are in [release.md](release.md); they run in the separate `Release` workflow and, after every merge to `main`, in the `Development build` workflow; neither runs on pull requests.

CI runs **no benchmarks** (owner decision, 2026-12-14). Shared runners are noisy, headless runs have
no renderer, and neither compares to the reference hardware. The harness and the reference scenarios
are covered by GdUnit tests for correctness; performance is measured locally on the
[reference hardware](performance/reference-hardware.md) with `tools/benchmarks/run-baseline.sh` (see
[benchmarks.md](benchmarks.md)).
