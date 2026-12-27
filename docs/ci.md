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
| [`tools/ci/godot-import.sh`](../tools/ci/godot-import.sh) | Runs `godot --headless --import` and fails on a non-zero exit code or on any `ERROR:`, `SCRIPT ERROR:`, or `USER ERROR:` line. An import still running after `COHORS_IMPORT_TIMEOUT` seconds (default 180) fails with exit code 124 and an error naming the last file being imported; before the whole Godot process group is killed, it prints the stacks of all Godot threads (gdb, installed in the native job) or their kernel states. See [Hung imports](#hung-imports). |
| [`tools/ci/test-godot-import.sh`](../tools/ci/test-godot-import.sh) | Tests `godot-import.sh` with fake `GODOT` scripts: a hung import fails within the limit, names the last file, and leaves no process behind; exit codes and error lines still fail. Needs no engine. |
| [`tools/ci/clean-import-check.sh`](../tools/ci/clean-import-check.sh) | Packs the committed addon (`git archive` of `HEAD`, no native binaries, so the C# kernels run) into an empty project and runs the release [clean-install check](release.md) on it: Release C# build, headless import, demo boot, failing on any error line. The project import above reuses `godot/.godot/`; a fresh project parses the editor plugin's scripts before the C# global classes are registered, so a GDScript reachable from `plugin.gd` that is typed with a `[GlobalClass]` C# type fails only here (#371). |
| [`tools/ci/run-tests.sh`](../tools/ci/run-tests.sh) | Builds Debug, runs the GDScript suites (GdUnit4) and the C# suites (GdUnit4Net via `dotnet test`), and fails if either fails. See [testing.md](testing.md). |
| [`tools/ci/check-legacy-patterns.sh`](../tools/ci/check-legacy-patterns.sh) | Fails when `addons/cohors` or `demo` code uses `call_group` dispatch or references the deleted `Signals` autoload (M1-11), or has a `NavigationAgent2D` / `NavigationAgent3D` node or code (M3-09; the benchmark-only baseline actor is outside the checked folders); cross-module wiring goes through `EventChannel` and `EntityId`. |
| [`tools/ci/godot-export.sh`](../tools/ci/godot-export.sh) | Exports one preset and fails on a non-zero exit code or any error line. Godot can exit 0 when the .NET part of an export fails (for example without `Cohors.sln`), so the log is checked. |
| [`tools/ci/check-exported-demos.sh`](../tools/ci/check-exported-demos.sh) | Runs `check-exported-demos.gd` inside an exported `.pck` (`--main-pack`) and fails unless `DemoCatalog.discover()` finds one entry per `demo/<feature>/demo_entry.tres` and every listed scene. The export turns the `.tres` into remapped binary resources, so this proves discovery works outside the editor (#300). |
| [`.github/workflows/gdscript-soak.yml`](../.github/workflows/gdscript-soak.yml) | Runs `tools/repro/run-csharp-cached-resource.sh` 3 times, then the full GDScript suite 10 times in a row (90-minute limit), on pull requests that touch `NavigationGridResource` or its reload checks, and on demand with a `runs` input. It catches the intermittent cached C# Resource abort ([csharp-resource-lifetime.md](csharp-resource-lifetime.md), #497). |
| [`.github/workflows/website-pages.yml`](../.github/workflows/website-pages.yml) | Builds and deploys the documentation website (separate from the Godot gate). |

Every job in the workflows has a `timeout-minutes` limit (15 minutes for both `godot-ci.yml` jobs, which normally
take 1 to 5 minutes), so a hung step fails the run instead of holding the runner for GitHub's 6-hour default.

The job fails when the toolchain checksum does not match, when `dotnet build` fails, when the import
or an export reports an error, when a test fails, or when an export does not produce its binary, `.pck`, and .NET data
folder.

**Caching.** The downloaded archives are cached under a key built from the engine version, the
template version, the SDK version, and the hash of `setup-toolchain.sh`, so changing a pin starts a
cold run. NuGet packages are cached by SDK version and the `godot/**/*.csproj` hash.

**Changing the pin.** Update the versions and checksums in `setup-toolchain.sh`, the cache key in
`godot-ci.yml`, and ADR-015 together, in one PR.

## Hung imports

The headless import in the native job twice stopped at the texture reimport (`reimport | light.png`
repeated once per second) until the job was cancelled (#420). This was a deadlock in Godot 4.8, not in
Cohors or the native extension. A local loop of clean imports reproduced it once in 108 runs without the
extension, and in none of 109 runs with it. Resolved against the release's debug symbols
(`Godot_v4.8-stable_mono_linux.x86_64.debugsymbols.zip` on
[godot-builds](https://github.com/godotengine/godot-builds/releases/tag/4.8-stable)), the stacks show:

- one import worker in `ensure_betsy_exists()`, holding `betsy_mutex` and waiting for
  `BetsyCompressor::init()`, whose `command_queue.push_and_sync` never returns;
- three import workers blocked on `betsy_mutex`, from `ResourceImporterTexture::import` →
  `Image::_compress_from_channels` → `_betsy_compress_s3tc`;
- the main thread in `EditorFileSystem::reimport_files`, still printing the progress line.

Betsy is the GPU texture compressor. Every texture imported as VRAM compressed calls it for S3TC, even
headless, where there is no GPU and it falls back to the CPU after initializing. Upstream:
[godotengine/godot#114121](https://github.com/godotengine/godot/issues/114121) (open, reproduced on
4.7 and 4.8, same `push_and_sync` in `BetsyCompressor::init()`).

**Workaround.** `project.godot` sets `rendering/textures/vram_compression/compress_with_gpu=false`.
Godot checks this setting before it calls Betsy (`Image::_compress_from_channels`), so the import never
enters the deadlocking code; under gdb, a clean import hits a breakpoint on `ensure_betsy_exists` without
it and never with it. VRAM textures are then compressed on the CPU, which headless imports do anyway,
and which costs the editor little for this project's textures. Remove the setting once the upstream
issue is fixed in the pinned Godot version.

`godot-import.sh` still stops any import after 3 minutes (a normal one takes about 10 seconds) and does
not retry, so a new hang fails with its last file and stacks. The log prints where Godot was mapped
(`Godot mapped at:`): frame address − start of that mapping = address in the debug symbols file
(`addr2line -f -C -e <debugsymbols> <offset>`).

## Reproduce locally (Linux x86_64)

```sh
# Install the pinned toolchain into your home directory (or set TOOLCHAIN_CACHE, TOOLCHAIN_DIR,
# and GODOT_TEMPLATES to keep it elsewhere). It prints the GODOT and DOTNET_ROOT paths.
tools/ci/setup-toolchain.sh
export GODOT=~/.local/cohors-toolchain/godot/Godot_v4.8-stable_mono_linux_x86_64/Godot_v4.8-stable_mono_linux.x86_64
export DOTNET_ROOT=~/.local/cohors-toolchain/dotnet PATH=~/.local/cohors-toolchain/dotnet:$PATH

dotnet build godot/Cohors.csproj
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
