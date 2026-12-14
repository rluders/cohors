#!/usr/bin/env bash
# Export one preset with the pinned editor and fail on any export error (M0-03).
# Godot can exit 0 even when the .NET part of an export fails, so the log is checked too.
# Usage: GODOT=/path/to/godot godot-export.sh <preset> <output_path> [project_dir: default godot]
set -uo pipefail

preset="${1:?preset name}"
output="${2:?output path}"
project_dir="${3:-godot}"
log="$(mktemp)"
mkdir -p "$(dirname "$project_dir/$output")"
"${GODOT:?set GODOT to the pinned Godot .NET editor}" --headless --path "$project_dir" --export-release "$preset" "$output" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}

if [[ $status -ne 0 ]]; then
	echo "::error::Godot export of '$preset' exited with code $status"
	exit "$status"
fi
if grep -E '^(ERROR|SCRIPT ERROR|USER ERROR):' "$log" >/dev/null; then
	echo "::error::Godot export of '$preset' reported errors"
	grep -E -A2 '^(ERROR|SCRIPT ERROR|USER ERROR):' "$log"
	exit 1
fi
echo "Export of '$preset' OK"
