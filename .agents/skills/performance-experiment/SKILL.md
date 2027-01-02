---
name: performance-experiment
description: "Use when investigating architectural performance options such as batching, chunking, background work, scratch buffers, sparse/dense storage, generation counters, or simulation/presentation separation."
argument-hint: "Bottleneck, workload, candidate hypothesis, and applicable ADR"
---

# Performance architecture experiment

Design small, falsifiable experiments for performance architecture decisions. This skill is deliberately broader than a single issue and must not turn external implementation research into a porting task.

## Required sequence

1. Frame the problem: state the observed bottleneck, affected budget, representative workload, and evidence source.
2. Read constraints: inspect current ADRs, API contracts, determinism requirements, ownership, and language-tier boundaries. ADRs outrank generic practices.
3. Create a hypothesis: predict what changes, why, and which metric must improve. State correctness and memory risks.
4. Design the smallest experiment: keep the baseline intact; isolate one variable and avoid production architecture changes during research.
5. Validate correctness first: compare outputs/state transitions against a deterministic baseline across edge cases and seeds.
6. Measure both local and end-to-end cost: include scheduler, synchronization, allocation, data movement, FFI/GDExtension, and Godot frame/tick costs.
7. Decide: recommend no action, further experiment, or a separately scoped implementation issue. Record evidence and limitations.

## Experiment families

### Chunked and batched processing

Measure multiple chunk sizes and input distributions. Include work-unit overhead, scheduling overhead, tail latency, load imbalance, cache effects, and total tick time. Compare serial batching against parallel variants where threading is explicitly approved. Do not assume smaller chunks improve latency.

### Background computation and worker-local state

Define queue ownership, worker lifecycle, cancellation, back-pressure, exception/error propagation, result ordering, and safe publication. Worker threads must not touch Godot objects or SceneTree. Results need an explicit validity contract (for example, world/map revision) before application on the owning thread. Measure stale work, queue wait, synchronization, and end-to-end completion latency.

### Generation counters versus clearing/sparse structures

Compare generation-based visitation with clearing, bitsets, dense arrays, sparse sets, or other Cohors-native options on representative density patterns. Account for reset cost, memory overhead, wraparound, initialization, locality, and correctness under reuse. Do not treat a data-structure technique as universally faster.

### Reusable scratch storage

Measure allocation count/bytes, latency, memory retention, peak usage, and contention. Define per-query/per-worker ownership, maximum retained capacity, reset rules, and lifetime. Compare reuse with straightforward allocation and bounded alternatives; avoid hidden global mutable buffers.

### Simulation and presentation decoupling

Specify authoritative state, snapshot ownership, update frequency, interpolation, stale-state behavior, synchronization and deterministic replay implications. Measure total frame cost and latency, not just reduced work in the simulation function. Treat anecdotal or community benchmark figures as hypotheses until independently reproduced.

## Concurrency and determinism gate

Before recommending parallel execution, answer:
- Is the baseline bottleneck confirmed and large enough to justify concurrency?
- Can work be partitioned without shared mutable state?
- What are the deterministic reduction/commit rules?
- What prevents workers from touching Godot APIs/objects?
- How are cancellation, shutdown, errors, and stale results handled?
- What is the cost of dispatch, synchronization, and contention at target workload sizes?
- Does the result improve full tick/frame time rather than only kernel time?

Keep the single-threaded implementation as a reference and fallback until an ADR or approved task says otherwise.

## Clean-room and licensing boundary

External repositories, papers, discussions, and profiler examples may inform general problem framing only.

- Do not copy, translate, adapt, port, or mechanically recreate third-party source code.
- Do not copy comments, distinctive naming, file organization, or implementation expression.
- Do not treat an API shape or source-level implementation detail as a generic concept.
- Independently derive design and tests from Cohors requirements, constraints, and benchmarks.
- Record conceptual references and the independent design rationale when external work influenced an experiment.
- Verify the license and file-level notices before relying on any external material. If reuse, derivative-work status, or compatibility is uncertain, stop and request legal review.
- Do not add dependencies or GPL-covered code as part of a research experiment without explicit legal and architecture review.

## Experiment record

Each experiment should include:
- Question and hypothesis.
- External conceptual reference(s), if any, without reproducing their implementation.
- Workload, input distribution, scale, seed, and benchmark procedure.
- Baseline commit and candidate commit.
- Correctness/equivalence tests.
- Environment, build configuration, and profiler provenance.
- p50/p95/p99 or the strongest available statistics.
- Allocation, peak/retained memory, synchronization, and scaling.
- Kernel-level and end-to-end frame/tick impact.
- Decision, caveats, and follow-up issue if warranted.

## Output decision

Choose exactly one:
- **No action:** evidence does not justify a change or the benefit is negligible.
- **Further experiment:** a measurable uncertainty remains and a smaller experiment can resolve it.
- **Separate implementation issue:** evidence supports a change; scope, API/ADR impact, tests, and rollout need their own review.

Do not make production changes merely because an external engine has a similar feature.
