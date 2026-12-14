#!/usr/bin/env bash
# Import the project headless with the pinned editor and fail on any engine or script error (M0-03).
# Usage: GODOT=/path/to/godot godot-import.sh [project_dir: default godot]
set -uo pipefail

project_dir="${1:-godot}"
log="$(mktemp)"
"${GODOT:?set GODOT to the pinned Godot .NET editor}" --headless --path "$project_dir" --import 2>&1 | tee "$log"
status=${PIPESTATUS[0]}

if [[ $status -ne 0 ]]; then
	echo "::error::Godot headless import exited with code $status"
	exit "$status"
fi
if grep -E '^(ERROR|SCRIPT ERROR|USER ERROR):' "$log" >/dev/null; then
	echo "::error::Godot headless import reported errors"
	grep -E -A2 '^(ERROR|SCRIPT ERROR|USER ERROR):' "$log"
	exit 1
fi
echo "Headless import OK"
