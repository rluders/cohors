# Native code (C++ tier)

The high tier of the framework (ADR-005, ADR-008): an engine-independent C++20 core and a thin Godot
extension over it. Added in M2-08 as a scaffold; ports (M2-09, M2-10, M3-04, M5-02) fill it in.

## Layout

| Path | What it is |
|---|---|
| `native/CMakeLists.txt` | Top-level build; pins godot-cpp and Catch2 (versions and SHA-256). |
| `native/rts_core/` | `include/`, `src/`, `tests/`: the C++20 static library and its Catch2 tests. **Never includes Godot headers.** |
| `native/godot_extension/` | The GDExtension: `CohorsNative`, the only place that converts Godot types, and `cohors_native.gdextension`. |
| `tools/ci/build-native.sh` | Configure, build, run the Catch2 tests, and install the extension. |

## Pins

| Dependency | Version | Notes |
|---|---|---|
| Godot | 4.8-stable (.NET) | ADR-015. |
| godot-cpp | `10.0.1-stable`, `api_version` 4.8 | From v10, godot-cpp is versioned independently and targets an engine through `api_version` (ADR-015, amended). `compatibility_minimum = "4.8"`. |
| Catch2 | `v3.16.1` | Tests only. |

The dependencies are fetched as tarballs checked by SHA-256 (CMake `FetchContent`), and kept under
`native/build/_deps`.

## Build locally

Requirements: CMake ≥ 3.24, a C++20 compiler (GCC 12+, Clang 15+, MSVC 2022), Python 3 (godot-cpp
generates its bindings), and Ninja (optional).

```sh
tools/ci/build-native.sh
# Fedora and other distributions without a static libstdc++:
tools/ci/build-native.sh -DGODOTCPP_USE_STATIC_CPP=OFF
```

The first build compiles godot-cpp's generated bindings, which takes a few minutes; later builds are
incremental. The output is ignored by git, and binaries are never committed.

## How Godot finds the extension

The build writes `libcohors_native.<platform>.template_debug.<arch>` and `cohors_native.gdextension`
into `godot/addons/cohors/native/`. Godot scans the project for `.gdextension` files and loads the
ones listed in `godot/.godot/extension_list.cfg`.

- `build-native.sh` adds the entry to that list when the project was already imported. Godot 4.8 can
  crash on exit when a headless import discovers a new extension next to an existing `.godot` cache.
- If you delete the build, remove the line from `extension_list.cfg` too (or delete `.godot/`). A
  listed extension that is missing is an import error.
- Exports exclude `addons/cohors/native/*` until the release packaging work (M7-04) ships prebuilt
  libraries.

## What the core has

| Core (`rts_core`) | Adapter class | Used by |
|---|---|---|
| `version()`, `checksum()` | `CohorsNative` (static) | the scaffold probe (M2-08) |
| `GridMap`, `Pathfinder` (A*, Dijkstra) | `CohorsGridPathfinder` (RefCounted): `set_grid(width, height, cost, blocked)`, `find_paths(queries, algorithm, diagonal_policy, max_expansions)` | `GridNavigationBackend` with `Implementation` Native or Auto (M2-09); see [navigation](../navigation.md#native-grid-search-m2-09) |
| `build_flow_field` (`FlowField`) | `CohorsGridPathfinder.set_layout` / `build_flow_field`; `CohorsFlowField` (RefCounted): `sample_2d`, `sample_3d`, `get_dependencies`, `get_bytes` | the backend's flow sampling (M2-10); see [navigation](../navigation.md#native-flow-fields-m2-10) |

## Calling it

`CohorsNative` exposes static, batch-oriented methods; GDScript reaches them through `ClassDB`, so
scripts still parse when the extension is not built:

```gdscript
if ClassDB.class_exists(&"CohorsNative"):
	var version: String = ClassDB.class_call_static(&"CohorsNative", &"core_version")
	var sum: int = ClassDB.class_call_static(&"CohorsNative", &"checksum", PackedInt32Array([1, 2, 3]))
```

## Tests

- `native/rts_core/tests/`: Catch2, run by `ctest` (and `build-native.sh`).
- `godot/tests/gdscript/test_native_extension.gd`: GDScript → adapter → core, end to end. It skips
  when the extension is not built, unless `COHORS_REQUIRE_NATIVE=1`, as in CI, where absence fails.
- CI job **Native core and extension**: builds with a cached `native/build`, runs Catch2, imports the
  project headlessly with the extension, and runs the end-to-end suite.
