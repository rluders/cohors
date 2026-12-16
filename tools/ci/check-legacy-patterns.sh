#!/usr/bin/env bash
# Fails when framework or demo code reintroduces global wiring removed in M1-11:
# call_group dispatch or references to the deleted Signals autoload, and, since M3-09, the legacy
# NavigationAgent2D/NavigationAgent3D movement fallback: units move through the MovementSystem only.
# (The benchmark-only baseline actor in godot/benchmarks keeps its agent on purpose.)
# Usage: check-legacy-patterns.sh [project_dir: default godot]
set -euo pipefail
project="${1:-godot}"
pattern='call_group(_flags)?\(|(^|[^A-Za-z0-9_])Signals\.'
if matches=$(grep -rnE --include='*.gd' "$pattern" "$project/addons/cohors" "$project/demo"); then
	echo "Legacy global wiring found (use EventChannel and EntityId instead):" >&2
	echo "$matches" >&2
	exit 1
fi
# Scene nodes, and code that uses the class (comments may still name it).
agent_nodes=$(grep -rnE --include='*.tscn' 'type="NavigationAgent[23]D"' "$project/addons/cohors" "$project/demo" || true)
agent_code=$(grep -rnE --include='*.gd' --include='*.cs' 'NavigationAgent[23]D' "$project/addons/cohors" "$project/demo" \
	| grep -vE '^[^:]+:[0-9]+:[[:space:]]*(##?|//)' || true)
if [[ -n "$agent_nodes$agent_code" ]]; then
	echo "NavigationAgent2D/3D is gone from the framework and demos (M3-09); move units with the MovementSystem:" >&2
	echo "$agent_nodes$agent_code" >&2
	exit 1
fi
if grep -nE '^Signals=' "$project/project.godot"; then
	echo "The Signals autoload must not come back." >&2
	exit 1
fi
echo "No call_group dispatch, Signals references, or NavigationAgent nodes."
