#!/usr/bin/env bash
# Runs the M0.5-02 baseline matrix with a window and aggregates it.
#
#   GODOT=/path/to/Godot_v4.8-stable_mono tools/benchmarks/run-baseline.sh [OUT_DIR]
#
# For each scenario and scale: one warm-up run (run index 0, discarded) and RUNS measured runs, each in
# a fresh process. Close the editor and other load first, and keep each benchmark window visible:
# compositors throttle hidden windows and the harness then fails the run.
#
# Resumable: a measured run whose report.json exists is kept; re-running the script only runs what is
# missing (the warm-up run of a scale is repeated when any of its measured runs is). FRESH=1 starts over.
# Environment overrides: SCENARIOS, SCALES, RUNS, SEED, RESOLUTION, WARMUP_MS, MEASURE_MS, FRESH.
# GODOT defaults to `godot` on PATH. Default OUT_DIR: docs/performance/baseline.
set -euo pipefail
GODOT=${GODOT:-godot}
if ! "$GODOT" --version 2>/dev/null | grep -q '^4\.8\.stable\.mono'; then
  echo "GODOT ($GODOT) is not Godot 4.8-stable .NET: $("$GODOT" --version 2>/dev/null | tail -1)" >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$(realpath -m "${1:-$root/docs/performance/baseline}")"
scenarios=${SCENARIOS:-"reference_2d reference_3d"}
scales=${SCALES:-"100 500 1000 2000"}
runs=${RUNS:-3}
seed=${SEED:-1}
resolution=${RESOLUTION:-1280x720}
warmup_ms=${WARMUP_MS:-5000}
measure_ms=${MEASURE_MS:-10000}
method="windowed ${resolution}, vsync off, uncapped; per scale 1 warm-up run (discarded) + ${runs} measured runs in fresh processes; per run ≥ ${warmup_ms} ms / 120 frames warm-up, ≥ ${measure_ms} ms / 300 frames measured; seed ${seed}"

[ "${FRESH:-0}" = 1 ] && rm -rf "$out/runs"
for scenario in $scenarios; do
  for units in $scales; do
    missing=0
    for run in $(seq 1 "$runs"); do
      [ -s "$out/runs/$scenario/units_$units/run_$run/report.json" ] || missing=1
    done
    if [ "$missing" = 0 ]; then
      echo "== $scenario units=$units: done, skipping"
      continue
    fi
    for run in $(seq 0 "$runs"); do
      dir="$out/runs/$scenario/units_$units/run_$run"
      if [ "$run" -ne 0 ] && [ -s "$dir/report.json" ]; then
        echo "== $scenario units=$units run=$run: done"
        continue
      fi
      [ "$run" -eq 0 ] && dir="$(mktemp -d)"
      echo "== $scenario units=$units run=$run"
      log="$(mktemp)"
      if ! "$GODOT" --path "$root/godot" --resolution "$resolution" --windowed \
        --script res://benchmarks/benchmark_runner.gd -- \
        --scenario "$scenario" --units "$units" --run-index "$run" --seed "$seed" \
        --warmup 120 --frames 300 --warmup-ms "$warmup_ms" --measure-ms "$measure_ms" --out "$dir" >"$log" 2>&1; then
        grep -E 'benchmark_runner|ERROR' "$log" >&2; rm -rf "${dir:?}"
        echo "run failed: $scenario $units $run (re-run the script to resume)" >&2; exit 1
      fi
      if grep -E '^(ERROR|SCRIPT ERROR|USER ERROR)' "$log"; then
        echo "run logged errors: $scenario $units $run" >&2; exit 1
      fi
      [ "$run" -eq 0 ] && rm -rf "$dir"
      rm -f "$log"
    done
  done
done
"$GODOT" --headless --path "$root/godot" --script res://benchmarks/baseline/aggregate_baseline.gd -- \
  --in "$out/runs" --out "$out" --method "$method"
