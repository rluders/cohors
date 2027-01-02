---
name: efficient-cpp
description: "Use when designing, implementing, reviewing, or optimizing C++20 code in Cohors, especially native kernels, data-oriented systems, algorithms, allocations, and hot paths."
---

# Efficient C++ for Cohors

Use this skill to reason about performance without sacrificing correctness, determinism, maintainability, or the repository's architecture.

## Start with evidence and constraints

1. Identify the workload, expected scale, hot path, and user-visible budget (frame, tick, query, or load time).
2. Read the applicable ADRs and existing implementation before proposing a change. ADRs take precedence over generic optimization advice.
3. Establish a reproducible baseline with representative inputs and the current benchmark harness.
4. Separate algorithmic cost, memory behavior, synchronization, compiler effects, and integration overhead.
5. Make one focused change at a time; compare correctness and performance against the same workload.

Never optimize from intuition alone. A faster microbenchmark is not sufficient if end-to-end frame/tick time regresses.

## Data layout and containers

- Prefer contiguous storage (vectors, arrays, spans) when access patterns are sequential or batch-oriented.
- Reserve known or bounded capacity before repeated insertion; measure whether retained capacity is worth the memory.
- Choose ordered maps, hash maps, flat maps, sparse sets, bitsets, or dense arrays from the access pattern and key domain—not from a universal rule.
- Consider cache locality, pointer chasing, branch predictability, iteration cost, mutation cost, and memory footprint together.
- Avoid node-based containers in dense hot loops unless their insertion/erasure or stability properties are required.
- Use non-owning views for read-only inputs where lifetime and contiguity are explicit.
- Avoid repeated temporary strings, vectors, and intermediate collections in hot paths.

## Ownership, copies, and dispatch

- Make ownership explicit; use value semantics where cheap and clear, and smart pointers for actual ownership.
- Avoid unnecessary shared ownership and reference-count churn in hot loops.
- Pass large read-only values by reference or view; do not mechanically add references to small scalar-like types.
- Preserve move semantics, but do not add moves to local return values where they can inhibit copy elision.
- Prefer static dispatch only when it materially improves a measured hot path and does not create unreasonable code-size or compile-time costs.
- Keep type erasure, virtual dispatch, indirect calls, and callbacks where they improve architecture; measure before replacing them.

## Allocation and scratch memory

- Identify allocation frequency and lifetime before introducing pools, arenas, PMR allocators, object reuse, or scratch buffers.
- Prefer bounded, scoped, worker-local scratch storage for temporary batch work when measurements show allocator pressure.
- Define ownership, reset semantics, maximum retained capacity, failure behavior, and thread-safety.
- Guard against unbounded memory retention and stale references after buffer growth.
- Compare allocation count/bytes, peak and retained memory, contention, and latency—not just elapsed time.

## Algorithms and parallel work

- Analyze asymptotic complexity and constants using representative data distributions.
- Consider batching and coarse-grained work before adding threads.
- Keep the current single-threaded baseline unless benchmarks and an explicit architecture decision justify a scheduler.
- For parallel experiments, define chunk sizing, scheduling overhead, load imbalance, cancellation, deterministic merge order, and worker-local state.
- Workers must not access Godot objects or the SceneTree. Keep the native core engine-independent and perform safe result handoff at explicit boundaries.
- Use version/generation checks or equivalent validity mechanisms only after specifying wraparound, reset, and stale-result behavior.
- Preserve deterministic simulation results and existing public API contracts.

## Compiler and build configuration

- Compare the actual supported release configuration, not debug builds alone.
- Record compiler, version, target architecture, optimization flags, LTO/PGO state, and relevant CPU features.
- Use sanitizers and diagnostic builds for correctness; do not compare their timings with release timings.
- Do not introduce architecture-specific flags or dependencies without considering distribution targets and fallback behavior.
- Treat compiler flags as hypotheses to validate, not universal performance fixes.

## Cohors-specific boundaries

- Keep the C++20 domain core free of Godot types and APIs; Godot integration belongs in the GDExtension adapter.
- Cross the GDExtension boundary in coarse-grained batches; never introduce per-entity calls from GDScript/C# in hot loops.
- Compare native-kernel benchmarks with end-to-end Godot/GDExtension measurements.
- Preserve determinism, API contracts, and the existing single-threaded baseline unless a reviewed ADR/task changes them.
- Do not add dependencies solely because an external article or benchmark recommends them.

## Required optimization report

For every non-trivial optimization, record:
- Hypothesis and bottleneck evidence.
- Workload, input scale/distribution, seed, and benchmark command.
- Hardware, OS, compiler, build type, flags, and commit identifiers.
- Baseline and candidate correctness/equivalence results.
- Median and p95/p99 where sample size supports them; include variance or confidence intervals when available.
- Allocation count/bytes, peak/retained memory, and scaling when relevant.
- Native-kernel and end-to-end frame/tick impact.
- Trade-offs, limitations, and recommendation: reject, investigate, or propose a separately scoped change.

## Review checklist

- Is the measured path actually hot in a representative workload?
- Is the benchmark reproducible and statistically meaningful?
- Is complexity reduced, or merely moved elsewhere?
- Are memory growth, invalidation, lifetime, and concurrency safe?
- Are deterministic behavior and API compatibility preserved?
- Were both native and integration costs measured?
