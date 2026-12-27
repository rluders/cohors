#!/usr/bin/env bash
# Run tools/repro/csharp-cached-resource.gd N times and count the runs that abort (#497).
# A run passes when Godot exits 0: every load gave a usable grid and the engine did not abort. For each
# failed run it prints the exit code (134 = SIGABRT, 132 = SIGILL), the first FATAL line and the
# first error. Build the C# assembly (Debug) and import the project first.
# Usage: GODOT=/path/to/godot run-csharp-cached-resource.sh [runs: 10] [-- map loads garbage]
set -uo pipefail

godot="${GODOT:?set GODOT to the pinned Godot .NET editor}"
runs="${1:-10}"
shift || true
[[ "${1:-}" == "--" ]] && shift
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
log_dir="$(mktemp -d)"
failed=0

for ((run = 1; run <= runs; run++)); do
	log="$log_dir/run-$run.log"
	"$godot" --headless --path "$root/godot" --script res://../tools/repro/csharp-cached-resource.gd -- "$@" >"$log" 2>&1
	code=$?
	if [[ $code -eq 0 ]]; then
		echo "run $run/$runs: ok ($(grep -m1 'loads, .* lost' "$log"))"
	else
		failed=$((failed + 1))
		echo "run $run/$runs: FAILED with exit code $code (log: $log)"
		grep -m1 'FATAL' "$log" | sed 's/^/  /'
		grep -m1 '^ERROR:' "$log" | sed 's/^/  /'
	fi
done

echo "csharp-cached-resource: $((runs - failed))/$runs runs passed, $failed aborted or lost a grid"
[[ $failed -eq 0 ]]
