#!/usr/bin/env bash
# Fails when framework or demo code reintroduces global wiring removed in M1-11:
# call_group dispatch or references to the deleted Signals autoload.
# Usage: check-legacy-patterns.sh [project_dir: default godot]
set -euo pipefail
project="${1:-godot}"
pattern='call_group(_flags)?\(|(^|[^A-Za-z0-9_])Signals\.'
if matches=$(grep -rnE --include='*.gd' "$pattern" "$project/addons/cohors" "$project/demo"); then
	echo "Legacy global wiring found (use EventChannel and EntityId instead):" >&2
	echo "$matches" >&2
	exit 1
fi
if grep -nE '^Signals=' "$project/project.godot"; then
	echo "The Signals autoload must not come back." >&2
	exit 1
fi
echo "No call_group dispatch or Signals references."
