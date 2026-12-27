#!/usr/bin/env bash
# Check that the Cohors debug dock reads only nodes whose methods run in the editor (#476): in the
# editor, a node whose script is not a tool script is a placeholder without methods.
#  1. Opens godot/tests/editor/debug_dock_check.tscn in a headless editor and then runs it as a game,
#     and checks every panel: the editor must report the placeholders as "runs only in the game", the
#     game must read them, and both must read the tool-script sources.
#  2. Opens the sandbox, movement and combat demo scenes in a headless editor, where the dock
#     refreshes every 0.25 s on the edited scene.
# Any script error or nonzero Godot exit fails the check.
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
# Runs in this shell (not in a command substitution), so a failure counts. Fails on a script error or
# on a nonzero exit (a crash, or 124 from timeout).
check_run() {
	local label="$1" status="$2" output="$3"
	if grep -q "SCRIPT ERROR" <<<"$output"; then
		grep -A2 "SCRIPT ERROR" <<<"$output" >&2
		echo "::error::$label: script errors" >&2
		failures=$((failures + 1))
	fi
	if [[ $status -ne 0 ]]; then
		echo "::error::$label: Godot exited with code $status" >&2
		failures=$((failures + 1))
	fi
}

# Fails unless the run printed "debug_dock_check <panel>: " followed by text matching the ERE.
expect_panel() {
	local label="$1" output="$2" panel="$3" pattern="$4"
	local line
	line=$(grep -m1 "^debug_dock_check $panel: " <<<"$output")
	echo "$label ${line:-debug_dock_check $panel: (no report)}"
	if ! grep -Eq "^debug_dock_check $panel: ($pattern)" <<<"$line"; then
		echo "::error::$label: the $panel panel must match: $pattern" >&2
		failures=$((failures + 1))
	fi
}

editor=$(run --editor --path "$project_dir" --quit-after 2000 "$check_scene")
check_run "debug dock check (editor)" $? "$editor"
game=$(run --path "$project_dir" --quit-after 2000 "$check_scene")
check_run "debug dock check (game)" $? "$game"

# The tool-script sources (grid runtime, vision overlay, MovementSystem, EntityRegistry) read the same
# in both; the placeholders (GridNavigationBackend, SimulationFacade) say so in the editor only.
for mode in editor game; do
	output=${!mode}
	expect_panel "$mode:" "$output" grid "Revision: "
	expect_panel "$mode:" "$output" vision "No data: the vision backend has no stats yet"
done
expect_panel "editor:" "$editor" flow "No data: GridNavigationBackend runs only in the game"
expect_panel "editor:" "$editor" movement "Registered movers: 0$"
expect_panel "editor:" "$editor" ticks "No data: SimulationFacade runs only in the game"
expect_panel "editor:" "$editor" snapshot "No data: SimulationFacade runs only in the game"
expect_panel "editor:" "$editor" entities "Node entities: 0$"
expect_panel "game:" "$game" flow "Implementation: "
expect_panel "game:" "$game" movement "Registered movers: .*Simulated units: "
expect_panel "game:" "$game" ticks "No data: the simulation has not stepped yet"
expect_panel "game:" "$game" snapshot "No data: the simulation has no units"
expect_panel "game:" "$game" entities "Node entities: .*Simulated units: "

for scene in "${demo_scenes[@]}"; do
	output=$(run --editor --path "$project_dir" --quit-after 600 "$scene")
	check_run "$scene (editor)" $? "$output"
done

[[ $failures -eq 0 ]] && echo "The debug dock reads the editor scenes without script errors"
[[ $failures -eq 0 ]]
