#!/usr/bin/env bash
# Check that the Cohors debug dock reads only nodes whose methods run in the editor (#476): in the
# editor, a node whose script is not a tool script is a placeholder without methods.
#  1. Opens godot/tests/editor/debug_dock_check.tscn in a headless editor and then runs it as a game.
#     The editor must report the placeholders as "runs only in the game", the game must read them.
#  2. Opens the sandbox, movement and combat demo scenes in a headless editor, where the dock
#     refreshes every 0.25 s on the edited scene.
# Any script error fails the check.
# Usage: GODOT=/path/to/godot check-editor-scenes.sh [project_dir: default godot]
set -uo pipefail

godot="${GODOT:?set GODOT to the pinned Godot .NET editor}"
project_dir="${1:-godot}"
check_scene="res://tests/editor/debug_dock_check.tscn"
demo_scenes=(
	res://demo/sandbox/sandbox_2d.tscn
	res://demo/sandbox/sandbox_3d.tscn
	res://demo/movement/movement_2d.tscn
	res://demo/movement/movement_3d.tscn
	res://demo/combat/combat_2d.tscn
	res://demo/combat/combat_3d.tscn
)

run() {
	# --quit-after ends the demo scenes, and a check scene whose script errors before it quits.
	timeout 300 "$godot" --headless "$@" 2>&1
}

failures=0
# Runs in this shell (not in a command substitution), so a script error counts as a failure.
no_script_errors() {
	local label="$1" output="$2"
	if grep -q "SCRIPT ERROR" <<<"$output"; then
		grep -A2 "SCRIPT ERROR" <<<"$output" >&2
		echo "::error::$label: script errors" >&2
		failures=$((failures + 1))
	fi
}

editor=$(run --editor --path "$project_dir" --quit-after 2000 "$check_scene")
no_script_errors "debug dock check (editor)" "$editor"
game=$(run --path "$project_dir" --quit-after 2000 "$check_scene")
no_script_errors "debug dock check (game)" "$game"
echo "editor: $(grep -m1 "^debug_dock_check flow" <<<"$editor")"
echo "game:   $(grep -m1 "^debug_dock_check flow" <<<"$game")"
if ! grep -q "^debug_dock_check flow: No data: GridNavigationBackend runs only in the game" <<<"$editor" \
	|| ! grep -q "^debug_dock_check ticks: No data: SimulationFacade runs only in the game" <<<"$editor"; then
	echo "::error::the editor must report the placeholder sources as running only in the game" >&2
	failures=$((failures + 1))
fi
if ! grep -q "^debug_dock_check flow: Implementation" <<<"$game" \
	|| grep -q "runs only in the game" <<<"$game"; then
	echo "::error::the game must read every source" >&2
	failures=$((failures + 1))
fi

for scene in "${demo_scenes[@]}"; do
	no_script_errors "$scene (editor)" "$(run --editor --path "$project_dir" --quit-after 600 "$scene")"
done

[[ $failures -eq 0 ]] && echo "The debug dock reads the editor scenes without script errors"
[[ $failures -eq 0 ]]
