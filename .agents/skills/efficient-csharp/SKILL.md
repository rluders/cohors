---
name: efficient-csharp
description: "Use when designing, implementing, reviewing, or optimizing C#/.NET code in Cohors, including Godot gameplay rules, managed hot paths, allocation and GC behavior."
---

# Efficient C# for Cohors

Optimize managed code from measured workload behavior, while keeping gameplay semantics, Godot lifecycle rules, and the framework's public contracts intact.

## Measure before changing

1. Identify the exact frame/tick path, object count, allocation source, or latency budget.
2. Read relevant ADRs and the current C#/.NET target before choosing APIs.
3. Capture a reproducible baseline in the real Godot .NET runtime as well as any isolated microbenchmark.
4. Warm up the JIT and separate startup, tiered compilation, steady-state execution, and GC effects.
5. Change one factor at a time and validate behavior and end-to-end impact.

## Collections and iteration

- Prefer concrete generic collections in hot paths when they avoid interface dispatch or boxing.
- Pre-size lists, dictionaries, and hash sets when useful capacity can be estimated.
- Select data structures based on lookup, iteration, ordering, mutation, and memory requirements.
- Avoid repeated LINQ pipelines, iterator materialization, closures, and intermediate collections in frame-critical loops unless measurements show they are harmless.
- Do not ban LINQ globally; use it for cold paths and clear declarative code.
- Avoid unnecessary array/list materialization or repeated enumeration.
- Prefer arrays or spans for tight, predictable contiguous processing where ownership and lifetime are clear.

## Allocation and GC

- Track bytes allocated per operation/frame and Gen 0/1/2 collections before attempting allocation-free rewrites.
- Watch boxing, captured lambdas, iterator state machines, params arrays, string interpolation in repeated paths, and interface conversions.
- Use Span/ReadOnlySpan for synchronous, bounded data processing; use Memory for heap-storable or async flows.
- Use ArrayPool only when pooling reduces measured pressure. Always return rented arrays in finally, respect the rented length, and never expose pooled storage beyond its lease.
- Consider readonly structs and in parameters only when they avoid meaningful copies; large mutable structs can make performance and semantics worse.
- Keep pooling and object reuse bounded, observable, and safe across exceptions and early exits.

## Async, callbacks, and dispatch

- Do not introduce async work into per-frame code without a clear scheduling and ownership model.
- Consider ValueTask only when synchronous completion is common and the API contract benefits; it is not a default replacement for Task.
- Avoid unbounded task creation and fire-and-forget work with unclear lifetime or error handling.
- Keep cancellation, result validity, ordering, and synchronization explicit for background work.
- Use delegates/interfaces where they improve extensibility; optimize indirection only when a profile identifies it as significant.

## Godot and Cohors integration

- Target the repository-pinned Godot .NET version and supported runtime; verify API availability before using newer framework features.
- Respect Godot node/resource lifecycle and thread-affinity rules. Do not access SceneTree or Godot objects from arbitrary worker threads.
- Keep cross-language calls coarse-grained and batch-oriented; do not call C++ once per entity in a hot loop.
- Keep responsibilities in the correct tier: GDScript glue, C# gameplay rules, and native C++ kernels as established by current ADRs.
- Preserve deterministic behavior and API contracts. Do not move simulation work between tiers based only on a microbenchmark.
- Do not use unsafe code, pinning, native memory, or custom allocators without a concrete measured requirement and a documented lifetime model.

## Runtime and build considerations

- Benchmark optimized builds with the same runtime and configuration users run.
- Record .NET runtime, Godot version, architecture, JIT/AOT mode, tiered compilation, PGO, and build configuration.
- Separate cold-start/JIT costs from steady-state frame cost.
- Treat ReadyToRun, NativeAOT, SIMD, intrinsics, and runtime switches as experiments; verify compatibility with Godot and target platforms.
- Use diagnostic/profiling builds to investigate behavior, not to claim release performance.

## Required optimization report

Record the workload and reproducibility details, baseline/candidate commit IDs, correctness checks, warm-up and repetition strategy, median and tail latency where meaningful, allocations and GC activity, memory retention, and full Godot frame/tick impact. State trade-offs and recommend reject, investigate, or separately scope the change.

## Review checklist

- Is this a measured hot path in the target runtime?
- Were JIT warm-up and GC effects handled?
- Does the rewrite reduce total work or only replace one allocation with another?
- Are pooled buffers, spans, references, and async results valid for their complete lifetime?
- Are Godot thread-affinity, deterministic behavior, and cross-language boundaries respected?
- Were end-to-end measurements compared with the isolated benchmark?
