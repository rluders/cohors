---
name: profile-performance
description: "Use when collecting, parsing, analyzing, comparing, or visualizing profiling data, traces, benchmark results, CPU samples, allocations, memory, or frame/tick timing for C++, C#, or GDScript."
argument-hint: "Target language, workload, profiler files, and comparison baseline"
---

# Profile and analyze performance

Turn profiler output and benchmark artifacts into a reproducible diagnosis. This skill covers C++ native code, C#/.NET, GDScript, and the complete Godot/GDExtension application path.

## Operating principles

- Profile before proposing an optimization. Treat source-level suspicions as hypotheses.
- Preserve original profiler files; analyze copies or export normalized summaries.
- Never fabricate samples, timestamps, call stacks, metadata, or missing measurements.
- Identify tool/version, capture mode, sampling/event frequency, time units, clock domain, process/thread, build configuration, and workload.
- Distinguish sampled CPU time, wall-clock duration, GPU time, allocation volume, retained memory, and frame/tick time.
- Separate native-kernel results from language-boundary and end-to-end results.
- Do not compare incompatible captures as if they were equivalent.

## Intake and inventory

1. List supplied files and identify format from content and metadata, not filename alone.
2. Record file size, capture interval, process, threads, symbols, timestamps, and available counters.
3. Detect truncation, missing symbols, dropped events, unsupported format versions, and incomplete captures.
4. Ask for a matching baseline only when the request requires a before/after conclusion; otherwise report a standalone diagnosis with the limitation.
5. Keep raw files unchanged and create derived artifacts in a separate output directory.

Common inputs include:
- Linux perf data and perf script output; folded stacks; FlameGraph-compatible collapsed stacks.
- Callgrind/Cachegrind output.
- Instruments exports and time-profile summaries.
- Visual Studio Profiler, ETW, WPA, PerfView, nettrace, EventPipe, and dotnet-trace exports.
- BenchmarkDotNet result JSON/CSV/markdown.
- Godot monitors, custom frame/tick CSV, timestamped logs, and GDScript instrumentation.
- CSV/JSON benchmark summaries and memory/allocation snapshots.

If a binary format cannot be decoded in the current environment, explain the required conversion/export and analyze any available companion summary. Do not claim to have inspected opaque bytes.

## Tool selection by language and environment

### C++ / native

- Linux: perf record/report for sampled CPU stacks; perf stat for hardware/software counters; perf script for export; Callgrind for deterministic call-count analysis when appropriate.
- Cross-platform: Instruments on macOS; Visual Studio Profiler/ETW or a compatible profiler on Windows.
- Use symbolized optimized builds with debug symbols when practical. Record compiler and flags.
- Interpret sampling profiles as statistical estimates, not exact function timings.
- Check whether the profile includes the GDExtension boundary and the Godot host process.

### C# / .NET

- Use dotnet-trace/EventPipe for runtime events and CPU sampling; dotnet-counters for live counters; PerfView or WPA for ETW workflows; speedscope where the exported format is compatible.
- Use BenchmarkDotNet for controlled microbenchmarks; preserve its raw exports and environment metadata.
- Inspect GC pause/time, allocation rate, heap size, contention, thread-pool activity, JIT/tiering, and exceptions where captured.
- Distinguish managed stacks from native runtime/engine frames and identify missing symbols or runtime frames.

### GDScript / Godot

- Use the Godot built-in Profiler/Debugger monitors and reproducible project scenarios.
- Capture frame time, script/function time, physics time, process time, draw/render waits, object/resource counts, and memory metrics available in the pinned Godot version.
- Add lightweight CSV instrumentation only when the built-in profiler cannot answer the question. Keep instrumentation identical between baseline and candidate.
- Do not infer per-function precision from coarse frame-level monitors.
- For engine/plugin integration, correlate script time with native/GDExtension work and total frame/tick time.

## Normalize and validate data

Build a normalized table with the fields actually present, such as:
- run_id, revision, scenario, language, process, thread
- timestamp or interval, duration, unit
- symbol/stack, self, inclusive, sample_count
- alloc_bytes, alloc_count, gc_pause, heap_bytes
- frame_ms, tick_ms, p50_ms, p95_ms, p99_ms
- environment metadata and profiler provenance

Rules:
- Preserve original values and units; convert only in derived columns.
- Keep missing values null/unknown, not zero.
- Avoid summing overlapping inclusive call-tree values.
- Normalize sampling profiles by sample count or weight, not by assuming each sample is an exact duration.
- Confirm timestamp monotonicity, duplicated records, sampling interval, and aggregation semantics.
- Group by comparable workload and environment before calculating deltas.

## Analysis workflow

1. Sanity check: verify duration, sample counts, units, process/thread coverage, and workload metadata.
2. Find hotspots: rank self time and inclusive time separately; inspect stacks and callers before assigning causality.
3. Classify bottleneck: CPU compute, algorithmic complexity, cache/memory access, allocation/GC, synchronization, I/O, GPU/render wait, scheduler, or boundary overhead.
4. Quantify concentration: report the contribution of top functions/categories and how much of the capture is unknown/unattributed.
5. Compare runs: align scenario, input size, warm-up, hardware, build mode, runtime, and profiler settings. Report absolute and relative changes.
6. Check tails: report supplied p50/p95/p99 values when their provenance (source/tool, workload, run, and aggregation method) and limitations are stated, even if raw timing observations are unavailable. Require raw observations to calculate new percentiles or validate the underlying distribution. Explain when only aggregate samples exist and avoid implying independently verified distributional behavior.
7. Check scaling: compare multiple input sizes where available; do not extrapolate beyond observed ranges without labeling it.
8. Validate whole-system effect: relate hotspot changes to frame/tick time, memory, and cross-language overhead.
9. Recommend next experiment: one hypothesis, one controlled change, one success metric, and a rollback criterion.

## Comparisons

For baseline B and candidate C, calculate only when both values are valid:
- Absolute delta: C - B
- Relative change: (C - B) / B * 100%
- Speedup for lower-is-better duration: B / C
- Allocation reduction: (B - C) / B * 100%

State whether positive change is improvement for the metric. Avoid percentage claims when the baseline is zero or too small. Include sample count and uncertainty when available.

For regressions, report both absolute and relative values; a tiny percentage on a large budget can still matter, and a large percentage on noise may not.

## Visual outputs

Create charts only from validated data. Suitable outputs:
- Ranked horizontal bars for top self-time hotspots.
- Stacked bars for CPU category composition, only when categories are mutually exclusive.
- Flame graphs or icicle plots from compatible folded/collapsed stacks.
- Before/after bars or slope charts for matched metrics.
- Line charts for frame/tick time across frames or workload sizes.
- Histograms/box plots for distributions when raw observations are available.
- Scatter plots for latency versus input size or allocations versus runtime.

Every chart must state metric, unit, run/revision, workload, and sample count where relevant. Avoid 3D charts, misleading dual axes, truncated baselines without annotation, and color-only distinctions. Include a text/table summary so the result remains accessible without images. Do not create a flame graph from data that lacks stack relationships.

## Deliverables

Produce a concise report containing:
1. Executive finding and confidence level.
2. Capture provenance and environment.
3. Input inventory and validation caveats.
4. Top hotspots with self/inclusive metrics.
5. Allocation/GC/memory and frame/tick observations where available.
6. Baseline-versus-candidate comparisons.
7. Charts with captions and units, when useful.
8. Ranked hypotheses and a minimal next experiment.
9. Explicit limitations and whether more data is required.

Do not convert correlation into causation. A profile locates cost in the captured workload; it does not prove why the code is expensive.

## Cohors-specific cautions

- Preserve the engine-independent native core. Godot types and SceneTree access remain in the adapter/main thread.
- Do not recommend threading until the existing single-threaded baseline and measured scheduler costs are understood.
- For worker experiments, call out synchronization, cancellation, version validity, result handoff, determinism, and worker-local memory.
- Compare native kernels and end-to-end Godot/GDExtension behavior.
- Respect the pinned Godot 4.8 .NET target and current ADRs.
- Never recommend adopting a dependency or copying third-party implementation just because a profiling tool or article uses it.
