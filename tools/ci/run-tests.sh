#!/usr/bin/env bash
# Run every test suite headless with the pinned toolchain (M0-04, ADR-021).
#   GDScript: GdUnit4 (godot/addons/gdUnit4) over res://tests/gdscript  -> godot/reports/
#   C#:       GdUnit4Net via `dotnet test` over godot/tests/csharp       -> godot/TestResults/
# Usage: GODOT=/path/to/godot run-tests.sh [project_dir]   (default project_dir: godot)
# Exits non-zero if either suite fails; both suites always run.
set -uo pipefail

project_dir="${1:-godot}"
godot="${GODOT:?set GODOT to the pinned Godot .NET editor}"
export GODOT_BIN="$godot"
cd "$project_dir"

echo "::group::C# build (Debug, with test packages)"
dotnet build RTSFramework.csproj --configuration Debug
build_status=$?
echo "::endgroup::"
if [[ $build_status -ne 0 ]]; then
	echo "::error::dotnet build failed"
	exit "$build_status"
fi

echo "::group::GDScript tests (GdUnit4)"
rm -rf reports
# --remote-debug to an unbound port stops Godot's interactive debugger on script errors (GdUnit4 runtest.sh).
"$godot" --headless --path . -s -d --remote-debug tcp://127.0.0.1:0 \
	res://addons/gdUnit4/bin/GdUnitCmdTool.gd --add res://tests/gdscript --ignoreHeadlessMode -c
gdscript_status=$?
echo "::endgroup::"

echo "::group::C# tests (GdUnit4Net)"
rm -rf TestResults
dotnet test RTSFramework.csproj --configuration Debug --no-build --settings .runsettings
csharp_status=$?
echo "::endgroup::"

echo "GDScript tests exit code: $gdscript_status"
echo "C# tests exit code: $csharp_status"
[[ $gdscript_status -eq 0 ]] || echo "::error::GDScript tests failed"
[[ $csharp_status -eq 0 ]] || echo "::error::C# tests failed"
[[ $gdscript_status -eq 0 && $csharp_status -eq 0 ]]
