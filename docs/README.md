# Cohors Documentation Map

Each topic has exactly one home. If two pages disagree, fix the one with lower precedence.

| Audience | Question | Home |
|---|---|---|
| Users | What is Cohors, how do I run it, what works today? | `website/content/docs/` (published at <https://rluders.github.io/cohors/>) |
| Users | How do I install the addon and build a first 2D or 3D prototype? | `website/content/docs/tutorials/` |
| Users | What does each public class, Resource, signal, and event do? | `website/content/docs/reference/api/` (with the C-xx and E-xx catalogs next to it) |
| Users | What changed, and what does `0.x` promise? | [`../CHANGELOG.md`](../CHANGELOG.md) |
| Users | Which prototype parts exist and what replaces them? | `website/content/docs/prototype-status.md` |
| Contributors | What do the genre demos show, and which extension points are missing? | [tutorials/genre-demos.md](tutorials/genre-demos.md) |
| Contributors | How is the repository laid out? | [STRUCTURE.md](STRUCTURE.md) |
| Contributors | How does CI work and how do I reproduce it? | [ci.md](ci.md) |
| Maintainers | How do I cut a release, install the package, or roll back? | [release.md](release.md) |
| Contributors | How do I run and write tests? | [testing.md](testing.md) |
| Contributors | Why does a C# Resource keep itself while cached, and which ones must? | [csharp-resource-lifetime.md](csharp-resource-lifetime.md) |
| Contributors | How do I keep the API reference and links correct? | `tools/ci/check-docs.py`, see [testing.md](testing.md) |
| Contributors | How is an entity identified (`EntityId`)? | [identity.md](identity.md) |
| Contributors | How does selection work, and how do I listen to it? | [selection.md](selection.md) |
| Contributors | How do projectiles resolve hits and stay separate from visuals? | [projectiles.md](projectiles.md) |
| Contributors | How do the 2D and 3D cameras differ? | [camera.md](camera.md) |
| Contributors | How are orders built, validated, and dispatched? | [commands.md](commands.md) |
| Contributors | How do queued, appended, and interrupted unit orders work? | [orders.md](orders.md) |
| Contributors | How do I write or swap a navigation backend? | [navigation.md](navigation.md) |
| Contributors | What does the editor debug dock show and how do I add a panel source? | [debug-dock.md](debug-dock.md) |
| Contributors | How does the in-game developer console run commands, and how is it kept out of release exports? | [dev-console.md](dev-console.md) |
| Contributors | How do HUD widgets find their modules, stay testable and take a theme? | [hud.md](hud.md) |
| Contributors | How do the steering stages turn a target into a velocity? | [movement.md](movement.md) |
| Contributors | How do I author a formation layout, add a new shape, or order a group into one? | [formation.md](formation.md) |
| Contributors | How do I get a component from an entity? | [components.md](components.md) |
| Contributors | How do modules exchange gameplay events? | [events.md](events.md) |
| Contributors | How do health, damage, and death work? | [combat.md](combat.md) |
| Contributors | How do squads, group membership, and squad orders work? | [squads.md](squads.md) |
| Contributors | How do resource nodes, stockpiles and collection events work? | [economy.md](economy.md) |
| Contributors | How does a module declare its inputs, outputs, and dependencies? | [modules.md](modules.md) |
| Contributors | How does framework code read positions in 2D and 3D? | [spatial.md](spatial.md) |
| Contributors | How does an entity change owner (capture, conversion, neutralization) and who is told? | [ownership.md](ownership.md) |
| Contributors | How do production queues work and who spawns the result? | [production.md](production.md) |
| Contributors | Where does a game describe what it can make and do (costs, requirements, producers)? | [game-data.md](game-data.md) |
| Contributors | How do numeric attributes and modifiers compose, expire and get evaluated? | [attributes.md](attributes.md) |
| Contributors | How do timed effects start, stack, tick and end, and how do they feed attribute modifiers? | [status-effects.md](status-effects.md) |
| Contributors | How is an upgrade applied atomically (cost, effects, scope, revoke)? | [upgrades.md](upgrades.md) |
| Contributors | How do team modifiers and strategic capabilities work (staging, revisions, elimination)? | [teams.md](teams.md) |
| Contributors | How is a team defeated and when does a match end (defeat conditions, alliances, draws)? | [match-rules.md](match-rules.md) |
| Contributors | How does a match start from a set of choices (map, player slots, factions, rules, seed)? | [match-setup.md](match-setup.md) |
| Contributors | How do generic tasks get assigned, interrupted and finished (lifecycle, claims, events)? | [tasks.md](tasks.md) |
| Contributors | How is per-team unlock state stored, requested and reported? | [unlocks.md](unlocks.md) |
| Contributors | How do building placement and construction sites work? | [construction.md](construction.md) |
| Contributors | How are prerequisites and unlock requirements expressed and evaluated? | [requirements.md](requirements.md) |
| Contributors | How do neighbour queries work (spatial hash, result cap, cell size)? | [spatial-index.md](spatial-index.md) |
| Contributors | How does grid visibility work (line of sight, cone, explored vs visible, events)? | [vision.md](vision.md) |
| Contributors | What shared geometry (occlusion height, terrain tags) is published for the planned vision, fire and cover queries to read? | [environment-geometry.md](environment-geometry.md) |
| Contributors | How do presentation adapters and snapshots reach the screen? | [presentation.md](presentation.md), [simulation-snapshot.md](simulation-snapshot.md) |
| Contributors | How is the C++ core built and loaded? | [native/README.md](native/README.md) |
| Contributors | Where are the measured performance reports? | [performance/reference-hardware.md](performance/reference-hardware.md), `performance/<scenario>/README.md` |
| Contributors | How are simulation entities stored (SoA arrays, ID allocator, component mask, memory)? | [entity-storage.md](entity-storage.md) |
| Contributors | How does the fixed-tick `SimulationWorld` step, and what caps catch-up? | [simulation.md](simulation.md) |
| Contributors | What does the simulation guarantee for replay (seed, command log, state hash, limits)? | [determinism.md](determinism.md) |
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
