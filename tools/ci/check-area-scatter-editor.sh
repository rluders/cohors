#!/usr/bin/env bash
# Check that AreaScatter3D's navigation filter places the same instances in the editor as in the game
# (#440): open godot/tests/editor/area_scatter_check.tscn in a headless editor, then run it as a game,
# and compare the counts it prints. Any script error fails the check.
# Usage: GODOT=/path/to/godot check-area-scatter-editor.sh [project_dir: default godot]
set -uo pipefail

godot="${GODOT:?set GODOT to the pinned Godot .NET editor}"
project_dir="${1:-godot}"
scene="res://tests/editor/area_scatter_check.tscn"

run() {
	# --quit-after stops a run whose scene never quits (a script error before the report).
	timeout 300 "$godot" --headless "$@" --path "$project_dir" --quit-after 2000 "$scene" 2>&1
}

failures=0
# Runs in this shell (not in a command substitution), so a script error counts as a failure; sets
# $reported to the run's report line.
reported=""
report() {
	local mode="$1" output="$2"
	if grep -q "SCRIPT ERROR" <<<"$output"; then
		grep -A2 "SCRIPT ERROR" <<<"$output" >&2
		echo "::error::$mode: script errors" >&2
		failures=$((failures + 1))
	fi
	reported=$(grep -m1 "^area_scatter_check " <<<"$output")
}

report editor "$(run --editor)"
editor=$reported
report game "$(run)"
game=$reported
echo "editor: ${editor:-no report}"
echo "game:   ${game:-no report}"
if [[ -z "$game" || "$editor" != "$game" || "$game" == *"=0"* ]]; then
	echo "::error::the editor and the game must report the same, non-zero instance counts" >&2
	failures=$((failures + 1))
fi
[[ $failures -eq 0 ]] && echo "AreaScatter3D places the same instances in the editor and the game"
[[ $failures -eq 0 ]]
