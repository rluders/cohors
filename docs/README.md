# Cohors Documentation Map

Each topic has exactly one home. If two pages disagree, fix the one with lower precedence.

| Audience | Question | Home |
|---|---|---|
| Users | What is Cohors, how do I run it, what works today? | `website/content/docs/` (published at <https://rluders.github.io/cohors/>) |
| Users | Which prototype parts exist and what replaces them? | `website/content/docs/prototype-status.md` |
| Contributors | How is the repository laid out? | [STRUCTURE.md](STRUCTURE.md) |
| Contributors | How does CI work and how do I reproduce it? | [ci.md](ci.md) |
| Contributors | How do I run and write tests? | [testing.md](testing.md) |
| Contributors | How is an entity identified (`EntityId`)? | [identity.md](identity.md) |
| Contributors | How does selection work, and how do I listen to it? | [selection.md](selection.md) |
| Contributors | How do the 2D and 3D cameras differ? | [camera.md](camera.md) |
| Contributors | How are orders built, validated, and dispatched? | [commands.md](commands.md) |
| Contributors | How do I write or swap a navigation backend? | [navigation.md](navigation.md) |
| Contributors | How do the steering stages turn a target into a velocity? | [movement.md](movement.md) |
| Contributors | How do I author a formation layout, add a new shape, or order a group into one? | [formation.md](formation.md) |
| Contributors | How do I get a component from an entity? | [components.md](components.md) |
| Contributors | How do modules exchange gameplay events? | [events.md](events.md) |
| Contributors | How does a module declare its inputs, outputs, and dependencies? | [modules.md](modules.md) |
| Contributors | How does framework code read positions in 2D and 3D? | [spatial.md](spatial.md) |
| Contributors | How do neighbour queries work (spatial hash, result cap, cell size)? | [spatial-index.md](spatial-index.md) |
| Contributors | How are simulation entities stored (SoA arrays, ID allocator, component mask, memory)? | [entity-storage.md](entity-storage.md) |
| Contributors | How do I run a benchmark and read its report? | [benchmarks.md](benchmarks.md) |
| Contributors | Which runtime warnings and signal wiring does the prototype have today? | [runtime-baseline.md](runtime-baseline.md) |
| Contributors | What did we decide and why? | [planning/plan/08-architecture-decisions.md](planning/plan/08-architecture-decisions.md) |
| Contributors | What do we build, in which order, and what is blocked? | [planning/execution/SEQUENCE.md](planning/execution/SEQUENCE.md) |
| Contributors | What exactly does task X require? | `planning/execution/M*.md` |
| Contributors and agents | How do I work in this repository? | [`../AGENTS.md`](../AGENTS.md) and `.agents/skills/` |

Rules:

- User documentation is written for the behaviour on `main` and is updated by the PR that changes the
  behaviour (execution rule 9). Until `0.1.0` there is no versioned documentation.
- Internal notes, plans, and decisions stay in `docs/`; they are never published as user docs.
- Prototype behaviour is documented only on the *Prototype status* page, never as API reference
  (ADR-027).
