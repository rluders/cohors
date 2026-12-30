---
title: Demos
description: Technical feature scenes that show each module in 2D and 3D.
---

The demos are **technical feature scenes, not a game**. Each one isolates a feature, ships as a 2D
and a 3D scene sharing the same scripts (the map-authoring demos, Path scatter and Area scatter, are
3D only), and has a README describing what to look at and the controls. A launcher lists them as cards.

## Play the game showcase

Want to see Cohors in a game context, rather than as isolated framework features? Visit the
**[Cohors Game Demo](https://rluders.github.io/cohors-game-demo/)** — a separate playable showcase
built around the framework.

<p align="center">
  <a href="https://rluders.github.io/cohors-game-demo/">
    <img src="https://raw.githubusercontent.com/rluders/cohors-game-demo/main/website/public/brand/cohors-wordmark.webp" alt="Cohors — open the game demo" width="280">
  </a>
</p>

<p align="center">
  <a href="https://rluders.github.io/cohors-game-demo/">
    <img src="https://raw.githubusercontent.com/rluders/cohors-game-demo/main/website/public/screenshots/ai-match.webp" alt="A Cohors game-demo match in progress, showing units and the battlefield" width="100%">
  </a>
</p>

<p align="center">
  <strong><a href="https://rluders.github.io/cohors-game-demo/">▶ Visit the Cohors Game Demo</a></strong>
</p>

The game showcase complements the technical scenes documented below: use it to experience Cohors
as a playable RTS, and use this page to inspect individual framework features and their controls.

## The launcher

![The demo launcher at 1920 × 1080: category chips, a 3 × 3 page of demo cards with thumbnails, and the paginator](./images/demo-launcher.webp)

The project opens `demo/launcher.tscn`. Each demo is a **card** with a 16:9 thumbnail, its title, a
one-line summary and a **2D** / **3D** badge for each variant it has. The cards are in pages: the
columns follow the window width and the rows its height (3 × 3 at 1080p), and the paginator under them
shows ◀ / ▶ and one dot per page. PageUp / PageDown and the gamepad shoulder buttons change the page.

At the top, **2D | 3D | All** shows only the demos with that variant (the choice is kept in the
settings), the search field matches the title, the summary and the tags, and the category chips
(Basics, Navigation, Movement, Presentation, Simulation, Combat, Vision, Economy, Gameplay, Map
authoring) show one group. The cards are grouped in that order.

A card opens the **details panel**: a larger thumbnail, the full description, **What to try** (the
controls and what to look for) and **Play 2D** / **Play 3D** for the variants the demo has. The last
variant you played has the focus; Enter plays it and Esc closes the panel. The whole launcher works
with the keyboard and a gamepad.

Two of the demos, both 3D, at 1920 × 1080:

![Simulation 5k in 3D: 5,000 units from snapshots, with the tick, stage and frame timings in the corner](./images/demo-simulation-3d.webp)

![Combat in 3D: melee and ranged units around a target, with attack ranges and the damage readout](./images/demo-combat-3d.webp)

## The in-demo menu

Every demo scene, also one run directly with F6, has a small **Menu** button in the bottom-right corner
(the `DemoShell` autoload of the demo project; it is not part of the addon and is hidden in the
launcher). **Esc** (or the gamepad Start button) pauses the scene tree and opens **Resume**,
**Settings**, **Back to demos** and **Quit**. Back to demos returns to the launcher on the same page,
with the same filter, search and category, and the demo's card focused.

## Settings

**Settings**, in the launcher header and in the pause menu, reads and writes through
[`CohorsSettings`](./systems/settings.mdx), so the values persist in `user://cohors_settings.cfg`.
Changes apply at once; **Reset to defaults** puts video, audio and the key bindings back (the
launcher's **2D | 3D | All** choice is kept). A run under `--script` (the
benchmark runner, the test runner, the thumbnail capture) does not load the saved settings, so its
results do not depend on what a player chose.

- **Video:** a quality preset, window mode, VSync, max FPS, 3D render scale, MSAA 2D and 3D, shadow
  quality and SSAO. **Low** sets a render scale of 75 %, no MSAA, low shadows and no SSAO; **Medium**
  (the default) a scale of 100 %, no MSAA and medium shadows, the project's engine defaults; **High** a
  scale of 100 %, MSAA 2× in 2D and 4× in 3D, high shadows and SSAO. Changing one of those values by
  hand makes the preset **Custom**. SSAO applies to the environment of the scene shown, so it changes
  only demos that have a `WorldEnvironment`.
- **Audio:** the master volume.
- **Controls:** the rebindable actions; click a binding and press a key or mouse button (Esc cancels).
  A key used by another action is shown next to it.

## Adding a demo

A demo is a folder `godot/demo/<feature>/` with its scenes, a `README.md` and a `demo_entry.tres`, a
`DemoEntry` that the launcher discovers; no shared file lists the demos.

| Field | Use |
| --- | --- |
| `title` | the card and details title |
| `summary` | the one-line text on the card |
| `description` | the full text of the details panel |
| `category` | the chip and group: `basics`, `navigation`, `movement`, `presentation`, `simulation`, `combat`, `vision`, `economy`, `gameplay` or `map_authoring` |
| `tags` | more words the search matches |
| `controls` | the "What to try" list, one line each |
| `thumbnail` | the card and details image, about 480 × 270 (optional) |
| `order` | the position within its category |
| `scene_2d`, `scene_3d` | the variants; leave one empty if the demo has only the other |

A test checks that every entry has a `summary`, a known `category` and `controls`. Without a
`thumbnail` the card shows a placeholder in the category colour with the title and the badges. To
capture one, run `GODOT=/path/to/godot tools/demo/capture-thumbnails.sh <feature>` on a machine with a
display (not on CI): it opens the demo, waits a few seconds, saves `demo/<feature>/thumbnail.png`,
imports it and sets the entry's `thumbnail`. Commit the image, its `.import` file and the entry if the
capture looks good.

| Demo | Shows | Milestone |
|---|---|---|
| Sandbox | camera, input, 2D/3D spatial adapter | M0 |
| Selection | click and box selection, ID-based orders | M1 |
| Navigation | grid bake, costs, A* paths, flow fields, debug overlays | M2 |
| Movement | steering, arrival, formations; S slows every unit and R roots one through the `movement_speed` attribute (#342) | M3 |
| Crowd | 1,000 units through a choke point | M3 |
| Simulation | 5,000 units drawn from snapshots | M4 |
| Vision | grid fog of war, reveal, minimap | M5 |
| Base builder | place a building, harvest, queue and produce a unit; a HUD resource bar with gold and population, highlighted while population holds the queue (#343, #412); new units leave by a free exit cell and walk to the rally point (#344); research an armor upgrade in the same queue, on living and later units (#444); the HUD control group bar and the selected building's production queue, with cancel, the population block and a rally button (#414); the HUD command card queues the unit (Q) and says why it is disabled (#415) | M6 |
| Combat and squads | two squads in formation take squad orders; melee, projectiles and a cooldown-bound ability destroy a target (M6-08); typed damage against armor classes (#337), an arcing shell with splash (#341), an energy shield on the target that absorbs, breaks and regenerates (#378), red units that pick their own targets by stance (#339), a VICTORY / DEFEAT banner from the match rules (#345), the HUD selection panel over the blue units (#413), and the HUD command card with their orders and Bravo's bolt on a cooldown sweep (#415); debug overlay | M6 |
| Downed and rescue | a turret puts three soldiers down instead of destroying them; a medic rescues two before they bleed out and is too late for the third, whose kill goes to the turret (#455) | M6 |
| Projectiles | instant, travelling and arcing projectiles resolved by the simulation (M6-03), hitting a ground target and an aircraft at altitude in 3D (#353) | M6 |
| Line of fire | a wall blocks a shot until it is destroyed (M8-08) | M8 |
| Harvesting | collectors gather and deliver as tasks, game-owned policies, cancel and reassign (M8-03) | M8 |
| Squads | two squads and individual units on one squad registry: squad orders, transfer, despawn, dissolve (M9-01) | M9 |
| Team modifiers | two teams with a doctrine each: passive modifier and strategic ability (M10-04) | M10 |
| Construction | placement preview and commit, builder work, cancellation, the host spawning the building (M8-04) | M8 |
| Path scatter | fence posts and seeded trees placed along `Path3D`s by `PathScatter3D`, snapped to the ground (#46) | — |
| Area scatter | seeded grass, bushes and rocks over an 80 × 80 m map by `AreaScatter3D` as chunked MultiMeshes: a noise mask, exclusions around a base and a resource field, rocks on blocked navigation cells; a click places a building and clears the cover under it (#379) | — |
| Formation layouts | line, grid, wedge and circle `FormationLayout` slots from their preview descriptions (M3-06) | M3 |
| Presentation adapters | one node unit bound to an `EntityId`, driven by a snapshot with explicit interpolation (M4-04) | M4 |
| MultiMesh crowd | 1,000 units drawn from snapshots through one `MultiMesh`, no per-unit nodes (M4-05) | M4 |
| Cover and terrain | directional cover queries with light and heavy walls and terrain tags; a demo-owned policy turns the facts into a multiplier (M8-09) | M8 |
| Cover positions | a squad finds positions in cover behind low walls, two searches per tick, one cell per unit; each unit re-checks its cell, and a flank threat or a destroyed wall sends it to a new one (#452) | — |
| Suppression | a blue firing line pins an advancing red group with harmless shots and near misses; `suppressed` and `pinned` hold status effects that slow and then stop each unit, the unit in cover takes half, and a cease fire lets them recover (#453) | — |
| Control points | two squads capture, contest and neutralize three control points through the ownership service (M11-02) | M9 |
| Movement domains | a ground, a water and an air unit on their own backends, with a ridge, a lake and a structure; line of fire and height-aware vision between them (M11-01, #346, #351, #352) | M11 |

The first piece of the Sandbox is in: `godot/demo/sandbox/sandbox_2d.tscn` shows one unit on a grid,
placed through the 2D spatial adapter, with a `CameraController2D` that pans (arrow keys, screen edges)
and zooms (mouse wheel), stopping at the map edges. Click or drag a box to select, in both sandboxes,
through the shared `SelectionManager`; Ctrl+0–9 saves a control group, 0–9 recalls it, and a quick second press centres the camera on it. Right-click issues a command in 3D. The project opens the launcher (`demo/launcher.tscn`), which lists every demo; the Sandbox 3D scene is
still the prototype scene described in [Prototype status](./prototype-status.md). Performance workloads live in
`benchmarks/`, not in the demos.

The Navigation demo (`demo/navigation/`, launcher entry "Navigation overlay") shows a 2D and a 3D grid
with walls, a costed patch, the grid backend, runtime obstacles, and the
[debug overlays](./systems/navigation.mdx#debug-overlays). Left click sets the flow goal and path end; right
click toggles a wall and the overlay shows the chunk revision change.

The Team modifiers demo (`demo/teams/`, launcher entry "Team modifiers") gives two teams a doctrine as data
on their team, with no commander entity, through [`TeamContextBridge`](./systems/gameplay.mdx#team-modifiers): red
units get build speed x1.5 and red holds a barrage, blue units get +0.25 and blue holds a recon sweep; each
unit's marker is scaled by its build speed as read through the team adapter (nothing is built). Both
abilities run through the ability runtime, which owns their cooldowns. Left click fires the red barrage at the
point, right click the blue recon; R revokes or re-grants the red doctrine and E eliminates blue. Every change
applies at the next tick.
