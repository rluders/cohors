#!/usr/bin/env bash
# Builds the native core, its Catch2 tests, and the Godot extension (M2-08), then runs the tests.
# The extension lands in godot/addons/cohors/native/. Extra arguments go to the CMake configure step
# (for example -DGODOTCPP_USE_STATIC_CPP=OFF where no static libstdc++ is installed).
# Usage: build-native.sh [cmake configure args...]
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/native/build"
generator=()
if command -v ninja >/dev/null 2>&1; then
	generator=(-G Ninja)
fi
cmake -S "$root/native" -B "$build" "${generator[@]}" -DCMAKE_BUILD_TYPE=Release "$@"
cmake --build "$build" --parallel
ctest --test-dir "$build" --output-on-failure
test -f "$root/godot/addons/cohors/native/cohors_native.gdextension"

# Register the extension in an already-imported project. Godot 4.8 can crash on exit when a headless
# import discovers a new extension next to an existing .godot cache; listing it up front avoids that.
list="$root/godot/.godot/extension_list.cfg"
entry="res://addons/cohors/native/cohors_native.gdextension"
if [[ -d "$root/godot/.godot" ]] && ! grep -qxF "$entry" "$list" 2>/dev/null; then
	echo "$entry" >> "$list"
fi
echo "Native core, tests, and extension OK"
