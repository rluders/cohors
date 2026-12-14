# Continuous integration

CI proves that a clean checkout builds the C# assembly, imports the project headless, and exports the
Windows and Linux desktop presets on the pinned toolchain (ADR-015). It runs on every pull request to
`main` and on every push to `main`.

## Layout

| File | Role |
|---|---|
| [`.github/workflows/godot-ci.yml`](../.github/workflows/godot-ci.yml) | One job: install toolchain → `dotnet build` → headless import → export Linux and Windows → upload `build-Linux` and `build-Windows` artifacts. |
| [`.github/scripts/setup-toolchain.sh`](../.github/scripts/setup-toolchain.sh) | Downloads and installs the Godot 4.8-stable .NET editor, its .NET export templates, and the .NET SDK 10.0.405. Every archive is checked against a pinned SHA-256 (Godot, from ADR-015) or SHA-512 (.NET, from Microsoft's release metadata) on every run, cached or not. |
| [`.github/scripts/godot-import.sh`](../.github/scripts/godot-import.sh) | Runs `godot --headless --import` and fails on a non-zero exit code or on any `ERROR:`, `SCRIPT ERROR:`, or `USER ERROR:` line. |
| [`.github/scripts/godot-export.sh`](../.github/scripts/godot-export.sh) | Exports one preset and fails on a non-zero exit code or any error line. Godot can exit 0 when the .NET part of an export fails (for example without `RTSFramework.sln`), so the log is checked. |
| [`.github/workflows/website-pages.yml`](../.github/workflows/website-pages.yml) | Builds and deploys the documentation website (separate from the Godot gate). |

The job fails when the toolchain checksum does not match, when `dotnet build` fails, when the import
or an export reports an error, or when an export does not produce its binary, `.pck`, and .NET data
folder.

**Caching.** The downloaded archives are cached under a key built from the engine version, the
template version, the SDK version, and the hash of `setup-toolchain.sh`, so changing a pin starts a
cold run. NuGet packages are cached by SDK version and the `*.csproj` hash.

**Changing the pin.** Update the versions and checksums in `setup-toolchain.sh`, the cache key in
`godot-ci.yml`, and ADR-015 together, in one PR.

## Reproduce locally (Linux x86_64)

```sh
# Install the pinned toolchain into your home directory (or set TOOLCHAIN_CACHE, TOOLCHAIN_DIR,
# and GODOT_TEMPLATES to keep it elsewhere). It prints the GODOT and DOTNET_ROOT paths.
.github/scripts/setup-toolchain.sh
export GODOT=~/.local/cohors-toolchain/godot/Godot_v4.8-stable_mono_linux_x86_64/Godot_v4.8-stable_mono_linux.x86_64
export DOTNET_ROOT=~/.local/cohors-toolchain/dotnet PATH=~/.local/cohors-toolchain/dotnet:$PATH

dotnet build RTSFramework.csproj
.github/scripts/godot-import.sh .
.github/scripts/godot-export.sh Linux build/linux/game.x86_64 .
.github/scripts/godot-export.sh Windows build/windows/game.exe .
```

With an editor and SDK already installed, skip the setup script and point `GODOT` at your pinned
Godot 4.8 .NET editor. A headless import can rewrite tracked `*.import` files; revert them unless the
change is about assets.

## Not covered yet

Tests (M0-04), benchmarks (M0-05), the performance gate (M0.5-04), macOS, consoles, code signing, and
release tagging.
