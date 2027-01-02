# Changelog

All notable changes to Cohors are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## Versioning policy (`0.x`, ADR-023)

Cohors uses [Semantic Versioning](https://semver.org/). Until `1.0.0`:

- A **minor** version (`0.N.0`) may contain breaking changes to the public surface (documented nodes,
  Resources, signals, `EventChannel`s, and the module registry APIs). Every breaking change is listed
  under **Changed** or **Removed** with what to do instead.
- A **patch** version (`0.N.P`) contains only fixes and backward-compatible additions.
- Anything not documented as public is internal and can change in any release. The public surface is
  listed in the [API reference](website/content/docs/reference/api/index.mdx), with the contracts C-01 to
  C-22 and events E-01 to E-10 it implements.
- **Deprecation window.** A public item planned for removal is listed under **Deprecated** with its
  replacement, and is not removed before the next minor release. A breaking change that could not be
  announced first is listed under **Removed** or **Changed**, marked **Breaking**.
- Serialized Resources (`.tres`) keep loading across patch releases; a minor release that changes a
  Resource's saved format says so under **Changed**.
- `plugin.cfg` is the source of truth for the version; a release tag is `v<version>`.
  `tools/release/check-version.sh` rejects a tag that disagrees with the files.

The release steps and the rollback path are in [docs/release.md](docs/release.md).

## [Unreleased]

### Added
- **Raise the crowd and simulation demo scale limits (#574 follow-up).** The crowd demo accepts up to 32,768 units
  across 32 maps, and the simulation demo/benchmark accepts up to 60,480 units across 9 vertically stacked map lanes.
  Single-lane layouts are unchanged; multi-lane routes keep each unit's start and destination inside its own map lane.
  The simulation demo's maximum-lane slot bounds are covered by a test.
- **Crowds of unit nodes move several times faster (#568).** `MovementSystem` keeps the per-unit movement
  state in C# and steps each group of units (one `MovementProfile` and domain) in one call, instead of
  several GDScript calls per unit per tick; with the native extension, the neighbour query and steering are
  one C++ call. Units move exactly as before. In the 3D crowd
  benchmark (Windows, headless, native steering) the 2,000-unit tick p95 went from 25.3 ms to 4.0 ms, and
  10,000 units take 22.5 ms.
  `MovementSystem.get_step_allocations()` is new and reports managed allocations and garbage collections.
  Rebuild the native extension to get the single call; an older build still works. Games that use
  `UnitEntity`, `UnitEntity2D`, or `UnitMover` orders and signals need no change. Removed from `UnitMover`:
  `begin_tick`, `steering_target`, `adjust_desired`, `end_tick`, and `neighbor_count`. The system writes
  host transforms itself and no longer calls `apply_transform` on a mover's adapter, so an adapter subclass
  that overrides it has no effect on movement.
- **The resource bar shows a new storage limit at once (#493).** `EconomyModule` emits
  `stock_capacity_changed(stock, capacity)` when a stock's capacity really changes (`set_stock_capacity`, or C#
  through `StockAt` and `ResourceStock.SetCapacity`, which raises the new `ResourceStock.CapacityChanged`), and
  `ResourceBarModel` follows it, so a raised or removed limit no longer waits for the next delivery. Setting the
  same value emits nothing. The payload names the stock, not a team and a resource: the capacity is per stock
  and applies to every resource type in it, so it has no resource of its own; a listener gets the owner with
  `team_of_stock(stock)` (-1 for a stock without a team) and compares with `stock_of_team(team)`.
- **The HUD selection panel (#413, part of #401).** `SelectionPanel` (`ui/selection_panel/selection_panel.tscn`,
  model `SelectionPanelModel`) shows the context's selection. One unit: its name and icon from its
  `CatalogEntry`, health and shield bars, its stance, order and current target. Several: a grid of cards grouped
  by kind, one card per kind with a count past `max_cards`. Click a card to select only that unit, Shift-click to
  remove it, Ctrl-click to select its kind; every change goes through `SelectionManager.select_ids`. It updates
  from `selection_changed`, the combat channel and the orders channel, and a unit destroyed while selected
  leaves it at once. `HudContext` gains a `catalog` export and an optional `kind_of(entity_id) -> StringName`
  for `bind()`. The theme gains `HudCard`, `HudCardLabel`, `HudHealthBar` and `HudShieldBar`. The combat demo
  shows the panel in 2D and 3D: its units now get their EntityIds from an `EntityRegistry`, blue's
  `SelectionManager` starts with every blue unit, and Space selects them again. `AttackComponent` gains a
  `stance_changed` signal, and a switch to passive that drops the acquired target now emits
  `target_acquired(null)`.
- **HUD control group bar and production queue (#414).** `ControlGroupBar`
  (`addons/cohors/ui/control_group_bar/control_group_bar.tscn`) shows the ten control groups of the
  `HudContext`'s `selection`: count and kind icon per slot; click to recall, double-click to centre, Ctrl+click to
  save the selection. `ProductionQueue` (`addons/cohors/ui/production_queue/production_queue.tscn`) shows the
  selected producer's queue: item icons (click to cancel), the head item's progress, the population-blocked
  state, and the rally point with a **Set rally** button that starts `CommandManager` move targeting. Both are a
  `RefCounted` model plus a scene, updated from signals only, and let go of entities that die or leave.
  `HudContext` gains a `catalog` export, an optional `kind_of` callable and `kind_for()`, `entry_for()` and
  `kind_name()`; the theme gains `HudSlot`, `HudSlotEmpty`, `HudSlotLabel` and `HudProgressBar`. The base-builder
  demo shows both: its entities are now registered and selectable (box select), and the building is group 1.
  `SelectionManager` gains an optional `combat_events` channel: an `ENTITY_DESTROYED` takes the entity out of its
  control groups while its Node stays in the tree, and a member whose `DamageableComponent` is not alive is never
  live. `ProductionComponent.get_charge(index)` reads what the queue charged for an item, and the queue's refund
  tooltip uses it; its new `queue_reset` signal fires when `use_population()` drops the queue. `HudContext.bind()`
  clears `team_of` and `kind_of` with null.
- **HUD command card (#415).** `CommandCard` (`addons/cohors/ui/command_card/command_card.tscn`) and its
  headless `CommandCardModel` show a fixed grid of buttons for the selection. The grid is 5 x 3 by default. It
  shows orders (`CommandCardOrder`; Move, Stop, Hold and Attack-move by default), abilities from
  `AbilityRuntimeBridge.get_slots` with a cooldown sweep and charges, and the `Catalog` entries the selected
  producer makes, with cost, time and requirements. A mixed selection shows the actions its kinds share plus
  the abilities of the most numerous kind. A disabled button says why in its tooltip (a requirement,
  resources, population, a full queue, a cooldown). Targeted buttons start `CommandManager.begin_targeting`,
  the others act at once. To use it, bind the `HudContext` with a `selection_channel` and the new optional
  `describe_entity(id) -> Dictionary` (`kind`, `orders`, `producer`). `HudContext` also gains
  `requirements`, `requirement_context` and `entity_channel`, and `bind()` clears
  `describe_entity` and `requirement_context` with null. `CatalogEntry.card_cell` places an entry on the
  card. `Catalog` validation reports two entries of one producer kind with the same hotkey or cell.
  `CommandManager.issue_stop()` queues a STOP for the selection. `AbilityRuntimeBridge.ticked(tick)` is
  emitted after every `tick()`, and the bridge gains `is_casting(owner)` and `set_cooldown_remaining(owner,
  slot, ticks)` (the combat demo's bolt keeps its cooldown when Bravo's leader changes). The base-builder demo (Footman, Q, while the building is selected; the
  card sits at the bottom centre) and the combat demo (the selected blue units'
  orders, Bravo's bolt) use the card; a card without its own `catalog` uses the context's (#413).
- **Production exits know what they are for (#504).** `ProductionComponent.find_exit_position(scene = null)`
  passes the scene on, and a `placement_world` with `query_exit(outline, scene) -> int` is asked that instead of
  `query(outline)`, so a ground unit and an aircraft in one queue each get their own exit, and the last item in
  the queue still finds one. During the search the finished item has already left the queue, so do not read
  `get_scene(0)` to know what the exit is for. Worlds with only `query()` keep working.
- **Demo thumbnails and screenshots (#489).** The launcher cards now show a captured thumbnail for 23 of
  the 25 demos (Presentation adapters and Line of fire keep the placeholder card, since their scenes show
  little at thumbnail size). The README and the Demos page show the launcher and two demos in 3D. To
  refresh a thumbnail, run `tools/demo/capture-thumbnails.sh <feature>` and commit the images that look good.
- **Charge research when it is queued, refund it on cancel (#480).** After
  `ProductionComponent.use_economy(economy, stock)`, `request_item(key, duration, cost, population, charge)` takes
  `charge` (`{type: amount}`) from the stock when it queues the item (all or nothing), refunds it on cancel by
  `cancel_refund_fraction`, and hands it over as `paid` on completion. The new `UpgradeModule.submit_paid(team, key,
  paid)` applies it without charging again, so spending the stock while the research runs no longer ends in
  `unaffordable`; a refused paid request (`already_applied` when two buildings finish the same upgrade) puts `paid`
  back into the team's stock. Paying when the upgrade is applied (`submit`) still works.
- **A Data table for catalog entries and game definitions (#411).** A **Data** page in the Cohors main screen
  (editor module `data_table`) shows every `CatalogEntry`, `BuildingDefinition` or `AbilityDefinition` in the
  project as a row, the entries inside a `Catalog` included, with one cost column per resource type and a
  read-only **File** column that tells rows of different files apart. Cells
  are edited in place, one `EditorUndoRedoManager` action each, and the editor's save writes the same `.tres`
  files. Click a column title to sort; filter by text and kind. Each row shows its `CohorsValidation` problems
  (`CohorsValidation.validate_catalog_entry`/`validate_catalog_entries`, from the new
  `Catalog.get_entry_warnings(index)`/`get_all_entry_warnings()`, which flag every entry on a cycle), and selecting
  it opens the resource in the inspector. Unit health and attack stats are read-only columns read from the
  scene's `DamageableComponent` and `AttackComponent`. The model is `DataTableModel`.

- **Configuration warnings on every public node, with quick fixes (#398).** Components, entities, combat
  components, presenters, the selection and command managers, `MovementSystem`, `StateMachine`,
  `CameraController`, `Minimap` and `FogOfWarManager` warn in the scene tree about wiring mistakes, with a
  message that names the fix (shared wording in `NodeWarnings`). Where a fix is mechanical, the node offers it
  through `get_configuration_fixes()`: add the missing `DamageableComponent`, assign the scene's event channel,
  set `root_entity` or `initial_state`. `NodeQuickFix` applies it as one undoable action from a box at the top of
  the inspector. `validate_project.gd` reports every node warning in scenes outside `addons/` as an error, so CI
  fails on them. The nodes are tool scripts only for their warnings and stay idle in the editor.
- **Reveal an area or an entity to a team for some time (#446).** `VisionManager.reveal_area(team, center,
  radius, ticks, line_of_sight = false)` and `reveal_entity(team, entity_id, radius, ticks, line_of_sight = false)`
  return a handle for `extend_reveal`, `cancel_reveal` and `get_reveal_ticks_left`. Time counts vision steps
  (`step_backend()`), so reveals are deterministic with `auto_step` off. A reveal sees through blockers and over
  heights unless `line_of_sight` is set. An entity reveal follows its entity, ends with it, and with radius 0 shows
  the entity alone. Reveals are no entities: no registry entry, minimap marker or event of their own. Fog, minimap,
  `is_entity_visible` and target acquisition see what they show. `VisionGrid` gains `set_reveal`, `remove_reveal`
  and `get_reveal_count` (`VisionReveal` and `GridVisionBackend.SetReveal` / `RemoveReveal` in C#). In the vision
  demos, `R` scans the point under the mouse and `M` marks the enemy behind the wall.
- **The HUD kit's shared structure and a resource bar (#412, part of #401).** `HudContext` (under
  `addons/cohors/ui/`) holds the modules the HUD reads: the selection and command managers and the event
  channels as exports; the economy, population and ability modules, the `local_team` and an optional
  `team_of` callable through one `bind({...})` call. A widget whose context lacks a module warns once and
  does not fail (`require()`). Each widget is a `Control` scene that draws a `RefCounted` model. The model
  updates from signals and events only. `HudContext` is a full-rect control that ignores the mouse, and its
  theme, the neutral `ui/theme/hud_theme.tres` by default, styles every widget. `ResourceBar`
  (`ui/resource_bar/resource_bar.tscn`, model `ResourceBarModel`) shows one item per resource type of the
  local team's stock, with an icon, the amount and the optional capacity. It also shows population
  `used / capacity` (units in training included; the tooltip gives the split), highlighted (`HudWarningLabel`) while population blocks production. It updates from
  `stock_changed`, `population_changed` and the production channel, and stops the mouse. The base-builder
  demo shows it in 2D and 3D, and its label no longer repeats gold and population.
- **`PRODUCTION_CANCELLED` (E-06, #412).** `ProductionComponent.cancel()` sends it to the component's
  `channel` with the cancelled item's `index`, so a listener (the resource bar's population highlight) knows
  that a held item left the queue. A component freed while its head item is held for population (a destroyed
  building) sends one for that item too.
- **Settings and key rebinding (#418).** `CohorsSettings` keeps the player's settings in one `ConfigFile`
  (`user://cohors_settings.cfg` by default): bindings in `input`, `master_volume` in `audio`, `window_mode` in
  `video`, plus the values (`register_setting`, with an optional validator) and actions (`register_action`) a
  game adds. `load_settings()` reads and applies it at startup; a corrupt file (kept as `<path>.bad`) or a bad
  entry falls back to the defaults with a warning (`get_warnings()`), and `save_settings()` writes it. The headless rebinding API (`get_rebindable_actions`,
  `get_binding`, `rebind`, `conflicts`, `all_conflicts`, `reset`, `reset_all_bindings`) covers the Cohors
  actions the project defines and the game's own; it writes `InputMap` and the file, never `project.godot`,
  refuses an action that is not rebindable, and reports a physical key and a logical key on the same key as a
  conflict. `unregister_action()` takes an action the player must not change off the list, and `reserve_key()`
  keeps a key the game reads itself (Escape by default) out of every binding.
- **Researched upgrades from GDScript, and production items that are not scenes (#444).** `UpgradeModule` is the
  GDScript face of `UpgradeSystem`: define an upgrade from an `UpgradeData` resource or a Dictionary (cost,
  modifiers with an optional `applies_to` entity kind, repeat policy and cap, exclusive group, requirement,
  revocable); it pays from the team stock of an `EconomyModule`, checks requirements with a `RequirementModule`
  against the context set per team (`set_requirement_context`), and puts the modifiers into an `AttributeBridge`.
  `submit` and `step(tick)` apply requests in order as transactions, then `upgrade_applied`, `upgrade_refused` (with
  the status) and `upgrade_revoked` fire; `is_owned`, `application_count` and `owned_by` answer what a team holds.
  `add_entity` gives a unit created later everything its team owns (`UpgradeSystem.ApplyToNewEntity`, with
  `UpgradeModifier.AppliesTo` and a `kindOf` adapter for one kind of entity). `ProductionComponent.request_item(key,
  duration, cost, population)` queues a research or any job by key in the same queue, with `item_completed(key)`,
  `item_cancelled(key, refund)` and `get_item(index)`. The base-builder demo researches plate armor through its
  building's queue (key **R**). See `docs/upgrades.md` for paying on apply or when the research is queued.
  **Updating:** `UpgradeData` is a new global class name. A game with its own `class_name UpgradeData` silently
  shadows it, with no error: the game's class wins and the Cohors resource cannot be reached by name (the
  Dictionary form of `UpgradeModule.define` still works). Rename the game's class when updating.
- **Change the maximum health of a living entity (#445).** `DamageableComponent.set_max_health(value, policy)`
  and `DamageModelBridge.set_max_health(maxHealth, policy)` change the maximum in place: shield layers, their
  values and armor, the damage types and the attribute binding stay. `MaxHealthPolicy` says what current health
  becomes: `KEEP_AMOUNT` (clamped to the new maximum), `KEEP_RATIO` or `ADD_DIFFERENCE` (`KeepAmount`,
  `KeepRatio`, `AddDifference` in C#). It never kills (a living entity keeps at least 1) and never revives (a
  dead or downed one stays at 0). A change emits `max_health_changed(max_health, current_health)` and publishes
  `GameEvents.MAX_HEALTH_CHANGED` (`max_health`, `current_health`, `previous_max_health`, `previous_health`),
  never `DAMAGE_APPLIED`.
- **Match setup (#417).** A `MatchSetup` Resource holds the choices a match starts from: the map scene, one
  `PlayerSlot` per player (`team`, `alliance`, `color`, `faction`, `controller`, `start_index`,
  `starting_resources`, `starting_units` as `CatalogEntry`), the faction doctrines, each alliance's defeat
  condition, a seed and an optional `MapDefinition` (#404) whose slots give the starts; without one, the map
  scene's `StartPosition2D` / `StartPosition3D` markers do.
  `MatchLoader.load_match(setup, parent)` builds the match in a fixed order (map, team stocks and starting
  resources, doctrines, starting units in a seeded layout, `MatchRulesBridge` teams and units, the local team
  on selection, vision and HUD nodes) and returns a `MatchLoadResult`; `MatchSession` emits `match_ended(result)`
  once when the rules end the match. `CohorsValidation` checks setups (unique teams, starts the map has, known
  factions, units with a scene).
- **Positions in cover (#452).** `CoverPositionFinder` searches the cells a unit can reach in its movement domain
  for the least exposed ones against a list of threats (ground position and height), optionally within weapon
  range and line of fire of a target, ranked by caller-given weights (exposure, walking distance, distance to the
  target), best first and deterministic. `CoverReservations` holds one cell per entity; `CheckClaim` re-tests a held
  cell so a flanked unit knows to move; `CoverPositionScheduler` runs many searches with a budget per tick.
  `CoverBridge` exposes them to GDScript (`find_positions`, `claim`, `release`, `check_claim`, `submit`, `process`,
  `set_blocked`, `set_domain_grid`, `bind_events`). New demo: `demo/cover_positions/`. Cost report:
  `docs/performance/cover-positions/`.
- **A Cohors main-screen tab that editor modules fill (#410).** `EditorModule` gains an optional
  `main_screen_page() -> Control`, with `main_screen_title()` and `main_screen_icon()`. `EditorModuleRegistry`
  adds one page per entered module that returns one, in module order, to a `TabContainer`
  (`mount_main_screen(host)`, `main_screen()`, `page_ids()`), and frees the pages in `exit_all`. `plugin.gd`
  shows that container as a **Cohors** tab next to 2D, 3D and Script, through a Godot 4.8 `EditorDock` in
  `DOCK_SLOT_MAIN_SCREEN`; with no page there is no tab. The first page, **Overview** (editor module
  `overview`), lists the project's modules and every problem `validate_project.gd` reports.
- **Map definitions and a reachability check (#404).** `MapDefinition` describes a playable map: name, size,
  preview, player slots (`MapPlayerSlot`: start, facing, starting units by catalog id, starting resources),
  team presets, resource spawns (`MapResourceSpawn`) and one `NavigationGridResource` per movement domain.
  `StartPosition2D`/`StartPosition3D` and `ResourceSpawn2D`/`ResourceSpawn3D` markers place them in the map
  scene, and **Read markers from scene** (`read_markers(root)`) copies them in. `get_warnings()` checks that no
  start is off the ground grid or on a blocked cell, that every start reaches every other start and its
  nearest spawn of each resource type, that no spawn is off the grid, that starts standing in another domain
  reach each other there, that the scene's start markers number the slots, and the definition's own fields.
  Without the .NET build it skips the grid checks and does not say so; `can_check_grids()` tells a direct
  caller, and `CohorsValidation` adds a warning.
  `CohorsValidation` reports it in the inspector and `validate_project.gd`. `MapPreview` and **Bake preview**
  render the ground grid for the map list; `bake_minimap_texture()` renders it over the map rectangle for
  `Minimap.background_texture`, so a grid with another origin or extent lines up. `NavigationGridResource.blocked_cells()` reads every blocked flag in one
  call. The movement and domains demos have a `MapDefinition`. The *New RTS map* template places two start
  markers (`StartPositions`). The new nodes are in Create Node and the new Resources in the inspector's
  **New …** menu, with their icons.
  **Updating:** these are new global class names (`MapDefinition`, `MapPlayerSlot`, `MapResourceSpawn`,
  `MapPreview`, `MapGridView`, `StartPosition2D`, `StartPosition3D`, `ResourceSpawn2D`, `ResourceSpawn3D`). A
  game script with the same `class_name` fails with "hides a global script class"; rename it when updating.
- **In-game developer console (#403).** `DevConsoleOverlay` (backquote opens it) over a `DevConsole`: a
  registry of text commands with tab completion, history, key bindings (`bind F5 give gold 500`) and a log.
  `DevConsoleCommands` registers the framework's commands per module, each through the module's public API:
  `give`, `pop`, `spawn` (through the game's spawner, at the cursor), `kill` / `damage`, `reveal` / `fog`,
  `speed` / `pause` / `step`, `finish`, `cooldowns`; `team <id>` switches the local player. Every line is sent
  as the new E-12 event `GameEvents.CONSOLE_COMMAND` (domain `debug`). Release exports have no console unless
  the project setting `cohors/debug/console_in_release` is on. `SimulationDriver` gains `TimeScale` and the
  console clock methods (`set_time_scale`, `get_time_scale`, `set_paused`, `is_paused`, `advance_ticks`), and
  `ProductionComponent.finish()` completes the item in progress. The base-builder demo has the console.
- **Team memory of seen enemies and dangerous places (#454).** `TeamMemoryBridge` (C# core `TeamMemory`) keeps,
  per team, the last known position, tick, kind and team of every enemy the team has seen, fed only by what it
  sees in a `VisionGrid`. A sighting is forgotten when the team sees its place empty, sees the enemy die
  (`report_death`), or after an optional expiry; buildings are kept for good. A coarse danger grid per team takes
  `add_danger(team, position, amount, radius)`, fades linearly per tick, and answers `get_danger`,
  `find_safest_point` and `find_most_dangerous_point`. `find_path(navigation, team, from, to, weight)` adds the
  danger as extra cost on a `GridNavigationBackend` (`GridPathfinder.Find` takes an optional `IGridCostOverlay`).
  `VisionManager.team_memory` feeds it at its update interval (`memory_kind`, `memory_permanent`);
  `DangerMapOverlay2D` and `DangerMapOverlay3D` draw it, and the `Minimap` shows "last seen here" marks
  (`show_last_seen`). Cost: about 1.4 ms per update with 1,000 entities and two teams
  ([report](docs/performance/team-memory/report.md)).
- **A downed state between alive and destroyed, with rescue (#455).** Opt-in per entity: a `DownedComponent` next
  to the `DamageableComponent` (or `DamageSystem.SetDownedRules` for simulation entities) puts the entity down at
  zero health instead of destroying it (`ENTITY_DOWNED`). Going down ends a move in progress (the owner's `stop()`).
  While down a bleed-out timer runs in ticks, the unit takes no orders or abilities through the `CommandValidator`
  (`recipient_downed`; a game that calls `AbilityRuntimeBridge.submit` directly checks
  `DownedComponent.is_entity_downed` itself), does not attack or launch projectiles and is not acquired as a target
  unless `targetable_while_downed`; damage above `finish_damage` finishes it. A rescuer in range (`begin_rescue`)
  stops the timer and brings it back with `rescue_health_share` of its health after `rescue_ticks`
  (`ENTITY_RESCUED`); an interrupted rescue continues or restarts. `ENTITY_DESTROYED` comes once, credited to whoever
  put it down. With `counts_while_downed` off a downed unit sees nothing, and leaves population
  (`PopulationModule.set_counted`) and match counts (`MatchRulesBridge.report_downed`, `report_rescued`) when the
  component's `population` and `match_rules` are set: the flag alone changes neither. Demo:
  `demo/downed/` (2D and 3D).
- **"Set up project" (#395).** **Project > Tools > Cohors: Set up project...** shows a plan, then adds only what is
  missing: the InputMap actions the Cohors managers read (select, command, queue_order, attack_move,
  hold_position, zoom, camera_rotate, control groups 0-9), the recommended physics tick rate when it is still the
  engine default, an optional folder layout, and script templates (unit, building, game module, editor module,
  ability effect handler, order handler) copied to `res://script_templates/`. It never overwrites a user value, so a
  second run plans no change; `validate_project.gd` reports the same items. `CohorsProjectSetup` holds the plan.
- **The Cohors nodes in the Create Node dialog, with icons (#394).** `plugin_types.gd` lists the 54 public
  nodes and 19 authorable Resources, grouped by module; each script declares an icon from the new
  `addons/cohors/icons/` set (`@icon` in GDScript, `[Icon]` in C#: one amber colour, readable on the light
  and dark editor themes) and a class description, so Create Node and the inspector's **New …** menu show
  them with icons and their Help text. Disabling the plugin removes the rows. The plugin table's rows lose
  the `icon` key: the editor shows the icon the script declares. The Install tutorial says where to find
  the nodes.
- **Scene templates (#396).** **Project > Tools > Cohors** has *New RTS map...*, *New unit...*, *New building...*
  and *New resource node...*, in 2D or 3D. A small dialog takes the name, folder, dimension and team, the map
  size for a map, and attack (melee or ranged), speed and health for a unit, and writes ordinary scenes and
  `.tres` files the user owns: a map is a world with camera, `SelectionManager`, `CommandManager`, a navigation
  grid of the chosen size, vision, fog (3D) and minimap, wired through its own selection and order
  `EventChannel`s, with one placeholder unit; it runs as created. A new map adds the input actions it reads
  (`select`, `command`, `zoom_in`, `zoom_out`, `camera_rotate`) when the project has none. The builder is
  `addons/cohors/editor/templates/scene_templates.gd`; see the [templates tutorial](website/content/docs/tutorials/templates.mdx).
- **`BuildingEntity2D` and `ResourceEntity2D` (#396).** The 2D variants of `BuildingEntity` and `ResourceEntity`,
  with the same exports, production, command and collection methods, for the 2D building and resource node
  templates.
- **Units act on move orders by themselves (#396).** `UnitEntity` and `UnitEntity2D` implement
  `_on_command_issued`: MOVE and ATTACK_MOVE walk to the point, STOP and HOLD stand still, ATTACK and FOLLOW
  are ignored. A unit script that defines its own `_on_command_issued` overrides it, as before.

- **Suppression from incoming fire (#453).** `SuppressionBridge` keeps an opt-in value from 0 to 1 per tracked
  entity (`track(id, team, resistance)`, `set_positions`). It rises with a shot at the entity and with shots and
  impacts within a radius of it, and falls by `recovery_rate` per second after `recovery_delay` seconds without
  fire. The amount and radius belong to the weapon: `AttackComponent.suppression` and `suppression_radius` (with
  `suppression_field`), `ProjectileData.suppression` and `suppression_radius` (a blast reaches at least its
  `blast_radius`; with `ProjectileSimulationBridge.set_suppression`), all 0 by default, so existing games are
  unchanged. Only enemy fire counts unless `friendly_fire`; `resistance` multiplies each hit (0 is immune), and
  `set_hit_multiplier` lets the game scale each hit, for example by cover. Named thresholds with hysteresis
  (`add_threshold(name, enter, exit, effect)`) hold a `StatusEffectBridge` effect while an entity is in them,
  removed on recovery and on death (`entities_destroyed`), and emit `threshold_entered` and `threshold_exited`;
  `get_suppression` and `get_thresholds` are the HUD reads. The C# core is `SuppressionField`
  (`ProjectileSpec.Suppression`, `ProjectileSimulation.Suppression`). New demo: `demo/suppression/`.
- **A damage matrix grid in the inspector (#409).** Selecting a `DamageTypeMatrixResource` shows a grid of
  damage types (rows) by armor classes (columns) instead of three flat arrays: add, rename, move and remove a
  type or class while every other cell keeps its value (new cells are 1), a red-grey-green colour scale, and a
  preview through the resource's own `resolve`. Each edit is one undo step over the three arrays. The
  reshaping is `DamageMatrixModel`, testable without the editor. `DamageTypeMatrixResource` is now a `[Tool]`
  script, so its methods run in the editor.
- **A demo launcher with cards, an in-demo menu and settings (#489).** The demo launcher shows a card per
  demo (thumbnail or a generated placeholder, title, summary, 2D / 3D badges) in pages that follow the window
  size, with a 2D | 3D | All toggle, a search and category chips, and a details panel with the description,
  what to try and Play 2D / Play 3D. A demo-only `DemoShell` autoload adds a Menu button and an Esc pause
  panel (Resume, Settings, Back to demos, Quit) to every demo scene; Back to demos keeps the launcher's page,
  filter and focus. The Settings screen stores video (quality presets, window mode, VSync, max FPS, render
  scale, MSAA, shadows, SSAO), audio and key bindings through `CohorsSettings`. `DemoEntry` gains `summary`,
  `category`, `tags`, `thumbnail` and `controls`; `tools/demo/capture-thumbnails.sh` captures thumbnails
  locally. All of it lives in `godot/demo/common/`; this change adds nothing to `addons/` (the
  `CohorsSettings` behaviour it uses, such as Escape reserved for a pause menu, comes from #418).
- **Read APIs for a HUD (#407).** `SelectionManager.get_control_group(digit)` returns a control group's live
  members (the ones a recall selects) and `get_control_group_count(digit)` their number. The new signal
  `control_groups_changed(digit)` fires once per change: on save or clear, as soon as a Node member leaves the
  tree (it died or despawned) or, on `ownership_events`, this team, and when a read prunes a member.
  `ControlGroups` gains `count(digit)`, `stored(digit)` and `remove(id)`. `AbilityRuntimeBridge.get_slots(owner)`
  lists an owner's live slots in slot order (`slot`, `ability_id`, `target_kind`, `passive`,
  `cooldown_remaining`, `charges`), empty for an unknown owner; `AbilityRuntime.CopySlots` is the C# read
  behind it.
- **Targeting mode for orders that need a target (#408).** `CommandManager.begin_targeting(order_type,
  payload)` lets a button start a `MOVE`, `ATTACK_MOVE` or the new `Command.ABILITY`: the next left click on
  the world issues it through the usual queue, validation and batch (Shift appends it, a replay is unchanged),
  and right click, Esc (`cancel_targeting_action`) or `cancel_targeting()` cancels. `is_targeting()` and the
  `targeting_changed(order_type)` signal follow it, `targeting_cursors` shows a cursor per order type (with
  `targeting_cursor_hotspots`, and `default_cursor` for a game's own arrow at the end), and
  clicks on HUD controls neither fire nor end it. An `ABILITY` command is submitted to the manager's
  `abilities` (`AbilityRuntimeBridge`) with the clicked point or entity. The simulation demo has an
  on-screen "Attack-move" button that uses it.
- **Team stocks and stock change events (#406).** `EconomyModule.create_team_stock(team, capacity)` creates
  the one stock a team owns (a second call, or a negative team, returns -1), `stock_of_team(team)` returns its
  handle and `team_of_stock(stock)` its owner (-1 for either when there is none); the handle API is unchanged.
  The new `stock_changed(stock, type, amount, delta)` signal fires once for each deposit or withdrawal that
  changes a stock, by any path (`deposit`, `withdraw`, `extract_into`, a harvest drop-off), with the new amount
  and the signed change, and never for a refused or zero change (`ResourceStock.Changed` in C#). Forward it as
  the new E-05 event `GameEvents.STOCK_CHANGED` (payload `team`, `type`, `amount`, `delta`) on the economy
  channel; the base-builder demo now keeps its gold in a team stock and does so.
- **Custom combat effect scenes (#376).** `CombatFx2D` and `CombatFx3D` take one optional `PackedScene` per
  effect kind (`muzzle_scene`, `tracer_scene`, `impact_scene`, `destruction_scene`, `smoke_scene`); empty
  keeps the built-in look. The scenes go into the same pools: each slot instantiates its scene once when the
  pools are built, and the fog checks and events are unchanged. Playing calls the root's `play()`, or restarts
  every particle node in the scene; stopping calls `stop()`, or ends their emission. `durations` sets how
  long each burst kind stays busy (default `CombatFxCore.DURATIONS`), and `CombatFx3D` gains `effect_scale`.
  The combat demo's destruction burst is now a scene of its own.
- **Game data: `Catalog` and `CatalogEntry` (#405).** A `CatalogEntry` Resource describes one unit, building,
  upgrade, ability or order (display name, description, icon, kind, scene or definition, cost, time, population,
  `requires`, hotkey, producer kinds); a `Catalog` lists them in order, looks them up by id and by producer kind,
  and `register_requirements(requirement_module)` defines each entry's `requires` in a `RequirementModule`.
  `CohorsValidation` reports duplicate ids, unknown `requires`, cycles, and a unit or building without a scene.
  `ProductionComponent` has `producer_kind`, `use_economy(economy, stock)` and `request_entry(entry)`, which
  charges the entry's cost from the stock (and refunds it on cancel itself, reporting a refund of 0) and queues it with the entry's time and
  population; `request(...)` is unchanged. The base-builder demo reads its unit from a catalog. See
  *Game data* (`website/content/docs/systems/game-data.mdx`).
- **One switch for automatic stepping (#387).** `VisionManager`, `AttackComponent` and `ProductionComponent`
  have `auto_step` (default `true`), with the meaning it has on `MovementSystem`: on, the node steps itself in
  `_physics_process`; off, nothing advances it and your fixed tick calls its public step (`step_backend()`,
  `tick(delta)`, `advance(seconds)`). The new page *Drive everything from one fixed tick*
  (`website/content/docs/systems/fixed-tick.mdx`) lists every step and the recommended order.
- **Status effects from GDScript (#389).** `StatusEffectBridge` runs a `StatusEffectSystem` for GDScript:
  register `StatusEffectData` resources (id, duration and period in ticks, a required stacking policy, maximum
  stacks, tag names, dispellable, remove-when-source-destroyed, and modifiers by attribute key), then `apply`,
  `remove`, `dispel` by tag name, `entities_destroyed` and `tick`, and read `get_effects(entity)` as Dictionaries.
  Modifiers go through `AttributeSetEffectSink` into the set of an `AttributeBridge` and leave with the effect.
  `effect_started`, `effect_refreshed`, `effect_periodic` and `effect_ended` (with the reason) are emitted after
  the state is committed; requests made from a handler are queued and run after the current signals. Invalid
  data is refused with a readable reason. The abilities tutorial's Sprint is now a status effect, and the team
  modifiers demo's recon gives blue units a timed build-speed buff.
- **Minimap background (#386).** `Minimap.background_texture` (optional) stretches a picture of the ground
  over the map rectangle, below the fog and the markers, over `Minimap.background_color` (default: the old
  red fill, so a minimap without a texture looks as before). Both can be changed at runtime. The background
  `ColorRect` in `minimap.tscn` is now named `BackgroundColor`. The 3D sandbox shows its ground texture on
  the minimap.
- **Stock capacity can change (#384).** `ResourceStock.SetCapacity(capacity)`, and `set_stock_capacity(stock,
  capacity)` and `stock_capacity(stock)` on `EconomyModule`, change the capacity of an existing stock in place, so
  storage can grow and shrink with its buildings without opening a new stock. Shrinking below the content keeps
  it and refuses deposits until there is room; `Room` is never negative. A negative capacity is refused.
- **Battlefield marks (#377).** `BattlefieldMarks2D` and `BattlefieldMarks3D`: a destroyed entity throws
  pooled debris (meshes or sprites, no physics bodies) that lands on the ground and fades, and leaves a fading
  ground mark (a decal in 3D). A `DebrisProfile` per entity kind sets the pieces, their count, size, speed,
  start area (`spread`, `start_height`) and material, and the mark; an entity without one leaves nothing. Fed by `ENTITY_DESTROYED` on the combat
  channel; every node is built with the pools and the oldest burst or mark is reused. The fog rule of
  `CombatFxCore` moved to `CombatFxFog` and is shared: new debris and marks in a hidden cell are not shown,
  and a mark once seen stays in explored cells. The combat demo uses them (`marks` export).
- **Absorption layers (#378):** shields, plating and barriers that take damage before health. `DamageModel`
  holds up to four ordered layers (`AbsorptionLayerSpec`: maximum, regeneration per second, delay after the last
  hit, an optional armor class of its own, stop-overflow, order), advanced deterministically by
  `DamageSystem.Tick(delta)`. A hit resolves against each layer's armor class and the unabsorbed share goes on to
  the entity's armor. `ShieldAttributes` lets M10-01 attributes change the maximum and the regeneration. Node
  entities get a `ShieldComponent` with the shield fraction and `hit`, `broken` and `restored` signals. New E-04
  events: `DamageAbsorbed`/`DAMAGE_ABSORBED`, `ShieldBroken`/`SHIELD_BROKEN`, `ShieldRestored`/`SHIELD_RESTORED`;
  `DAMAGE_APPLIED` keeps meaning health removed. Entities without a layer behave exactly as before. The combat
  demo's target carries an energy shield. See [docs/combat.md](docs/combat.md#absorption-layers-shields-and-barriers-378).
- **Area scatter (#379).** `AreaScatter3D`, a map-authoring `@tool` node: seeded ground cover (grass, rocks,
  trees, debris) over a rectangle or polygon, drawn as one `MultiMeshInstance3D` per layer, mesh and chunk so
  large maps cull by chunk. `AreaScatterLayer` sets the meshes, density, least spacing, random yaw and scale,
  seed, a mask texture with a threshold, and an optional filter on walkable or blocked `NavigationWorld` cells;
  exclusion rectangles and circles grow by a margin. The instance count is capped (`max_instances`) and
  reported (`instance_count()`, `is_capped()`, `generated`); `clear_area(rect)` removes the cover under a new
  building at runtime, and **Bake** keeps the MultiMeshes as plain nodes. Demo: `demo/area_scatter/`. See
  [Map authoring](website/content/docs/systems/map-authoring.mdx#area-scatter).
- `IDamageResolver.ResolveAgainst(request, layerArmor)`, a default interface method (it calls `Resolve`), runs once
  per absorption layer a hit reaches; `DamageTypeMatrixResolver` resolves it against the layer's class.
- Combat: `DAMAGE_APPLIED` and `ENTITY_DESTROYED` (E-04) carry `payload.damage_type` (`StringName`, empty
  when untyped) and `payload.kind` (`DamageableComponent.DamageSource`), and the C# `DamageApplied` and
  `EntityDestroyed` records carry `DamageType` and `Kind` from their `DamageRequest`, on every damage path,
  so a presenter can play one impact per damage type and source (#375). Existing keys are unchanged.
- Combat: `DAMAGE_ABSORBED` and `SHIELD_BROKEN` carry `payload.damage_type` and `payload.kind` of the hit, and the
  C# `DamageAbsorbed` and `ShieldBroken` records carry `DamageType` and `Kind` (trailing, with defaults), so a
  shield presenter can tell hits apart also when the layers absorb the whole hit (#393). `SHIELD_RESTORED` is
  unchanged; existing keys and positional arguments are unchanged.
- **Target extents (#380).** Attack range is measured to the nearest point of a target's extent, so a melee unit
  beside a building's wall reaches it. `TargetExtent` (a radius for units, an axis-aligned rectangle for footprints,
  or both) on `TargetState.Extent`; `AttackRules.InRange` is the one rule for `AttackRules.Check` (`AttackSystem`,
  `AttackBridge`), the acquisition scan, the leash and the attack decision, and the line of fire ends at the same
  point (`AttackRules.LineOfFireSegment`), so a building does not block shots at itself. `TargetAcquisition.MaxTargetExtent`
  widens scans; `TargetAcquisitionBridge.set_target_extents`. Node entities: `target_radius` and `target_size`
  exports on `BaseEntity` and `UnitEntity2D`, read by `TargetExtents`. Without an extent nothing changes. The
  combat demo's target is a building with a footprint that Alpha strikes from beside its wall.
- `AttackTarget.get_target_entity()` returns the held entity (#380).

- **Vision: heights for blocked cells (#421).** `VisionManager.set_blocked_cells(cells, blocked, top_height)` takes an
  optional occluder height: with `height_aware` on and no `environment`, the blocked cells occlude on flat ground up to
  it (cells without one up to `default_blocker_height`), so an aircraft above a 4 m wall sees past it and a ground
  unit does not. When `environment` is set it wins and these heights are not read. Backend: `VisionGrid.set_blocked_height`
  and `GridVisionBackend.SetBlockerTop`. Existing `set_blocked_cells` calls and flat vision are unchanged.
- **Vision: say when height-aware vision has no height data (#421).** `VisionManager` shows a configuration warning
  while `height_aware` is on and `environment` is empty, and pushes one warning on the first update with no height
  data (no environment, no blocked cell with a height), naming both ways to supply heights.

### Changed

- **`AbilityRuntimeBridge.get_slots` (#415)** adds `cooldown_ticks` and `max_charges` (the definition's) to
  each slot Dictionary. Code that compares a whole slot Dictionary must expect the two keys.
- **Combat demo (#415):** the bolt runs on `AbilityRuntimeBridge` instead of `AbilityLibraryBridge` and
  `AbilityBridge`, so the command card shows it. Its units are registered in an `EntityRegistry` and take
  orders from a `CommandManager`. The scripted scenario plays out as before.

- **Breaking (#480):** `ProductionComponent.item_completed` reports what the item paid. It is now
  `item_completed(key, paid: Dictionary)`; `paid` is empty for an item that charged nothing. Add the second
  argument to your listeners.

- **Breaking (#445):** `DamageModel.SetMaxHealth(max)` now takes a `MaxHealthPolicy`; pass
  `MaxHealthPolicy.KeepAmount` for the old clamping (the old call also refilled an entity at full health).
  Setting `DamageableComponent.max_health` after `_ready` now changes the model and keeps the health ratio
  (`KEEP_RATIO`); before, it changed only the property.
- **Breaking (#387):** `ShieldComponent.auto_tick` and `ConstructionSidebar.auto_advance` are renamed
  `auto_step`, so every self-stepping node is turned off the same way.
- **Breaking (#387):** `AttackComponent` advances its cooldown in `_physics_process` (it used `_process`), so the
  cooldown follows the physics step instead of the frame rate.
- `ProductionComponent.follow_simulation` and `unfollow_simulation` no longer call `set_physics_process`: while
  it follows a driver, `_physics_process` does not advance it, so it never advances twice, and a game's own
  `set_physics_process(false)` is no longer turned back on by `unfollow_simulation`.
- `RequirementModule` is a C# global class (#441): GDScript creates it by name (`RequirementModule.new()`)
  and can type variables with it, instead of loading `res://addons/cohors/dotnet/Requirements/RequirementModule.cs`
  by path. Loading by path still works. `Catalog.register_requirements` keeps a `RefCounted` parameter, so
  the addon still compiles before the C# classes are registered (#370, #371).
- `EconomyModule` and `PopulationModule` are C# global classes (#388): GDScript creates them by name
  (`EconomyModule.new()`, `PopulationModule.new()`) and can type variables with them, instead of loading
  `res://addons/cohors/dotnet/Economy/*.cs` by path. Loading by path still works. The base builder and
  harvesting demos and the economy tutorial use the names.
- `AttackTarget.target` accepts any `BaseEntity`, buildings included; before, a building silently became no target.
  `get_target_unit()` returns the entity only when it is a `UnitEntity`. `ProjectileAttackComponent.launch` fires at
  any held entity (#380).
- `AttackBridge.in_range` and `AttackBridge.check` take the target's extent as two more arguments,
  `targetRadius` and `targetSize` (pass `0.0, Vector2.ZERO` for the old behaviour). A `TargetAcquisitionBridge`
  chase moves to the nearest point of the target's extent (its position without one) (#380).
- `DamageResult` has an `Absorbed` property, and `Ignored` is false for a hit a layer absorbed. With layers,
  `Requested` is the resolved amount that reached health; `DamageModelBridge.apply_typed_damage` adds `absorbed`
  and `layers` to its result. Results for entities without a layer are unchanged.

### Fixed

- **The developer console shows the newest lines of its log (#506).** The log of `DevConsoleOverlay` is now
  a scrolling `RichTextLabel` that follows the newest line, `visible_lines` lines of its theme font high; the
  fixed 18-pixel lines of the old `Label` cut off the last lines (the answer just typed) with the default
  font or when a line wrapped. Older lines can be scrolled back to.
- **The developer console opens with the key left of 1 on every keyboard layout (#505).**
  `DevConsoleOverlay.toggle_key` is now a key position, compared with `physical_keycode` (with `keycode` for an
  event without a physical key), so the default `KEY_QUOTELEFT` also works where that key types an apostrophe
  (Brazilian ABNT2) or a dead circumflex (German). The character the key types, a dead key's included, is kept
  out of the input line.
- **The engine no longer aborts when a cached `NavigationGridResource` is loaded again while the .NET GC runs
  (#497).** A grid whose wrapper the GC collected could be handed back by `load()` (for example a map's
  ground grid), then fail with `Handle is not initialized` and abort the engine with
  `FATAL: Condition "gchandle.is_released()" is true`. A grid now keeps itself exactly while Godot's
  resource cache holds it, and lets go when another load replaces it or it is deleted. The reload checks run
  on CI again. The cause and the rule for other C# Resources are in `docs/csharp-resource-lifetime.md`;
  `tools/repro/csharp-cached-resource.gd` reproduces the engine bug.
- **A GDScript lambda given to a C# bridge is refused instead of losing every call (#492).**
  `AreaDamageBridge.set_damage_sink()` and `ProjectileSimulationBridge.set_damage_sink()` used to accept a lambda,
  then log `Attempt to call callable 'null::null' on a null instance` on every hit and lose its damage. Every bridge
  setter that keeps a `Callable` now refuses a lambda, or a callable without a valid object, with a `push_error`
  that names the fix (pass a bound method such as `damage_system.apply_damage`) and keeps what it had:
  `set_damage_sink()` on both bridges, `ContainmentBridge.set_acceptance()` and `set_passable()` (all now return
  `bool`), `ContainmentBridge.register_transport()` and `register_garrison()` (false, nothing registered),
  `AbilityRuntimeBridge.register_ability()` (false) and `set_cost_callables()` (now returns `bool`), as
  `ConstructionBridge.add_constraint()` and `SuppressionBridge.set_hit_multiplier()` already did. Pass a method
  (`_on_hit`, `object.method`) instead of `func(...): ...`.

- **A downed unit whose `DownedComponent` is removed is lost, not left half-down (#478).** Removing the
  component while its entity is down (freed, or taken out of the tree and not back by the end of the frame) used to
  leave the episode without a tick, with the unit taking orders and attacking while still down in the damage
  model. Now the `DamageableComponent` destroys it the way a bleed-out does: `ENTITY_DESTROYED` once, `other` the
  one that put it down, `payload.cause` `component_removed`, and `lost(killer, &"component_removed")` if the
  component still exists. Reparenting the component (out and back in the same frame) keeps the episode, and so
  does taking the whole entity out of the tree. A handler that matches on `cause` may need the new value.
- **3D drag handles when a component is selected (#477).** Selecting an `AttackComponent` or
  `ProductionComponent` in 3D now gives its entity draggable range and rally handles, as selecting the entity
  does. Godot gives handles only to the selected node's gizmo, so the gizmo draws markers for the active entity
  and the gizmos module takes the viewport input: a drag sets `attack_range` or `rally_offset` as one undoable
  action, and right-click or Escape cancels it. `EditorModule.forward_3d_gui_input(camera, event)` is a new
  optional hook for editor modules.
- **Set up project can repeat a failed save (#460).** When saving `project.godot` fails, Apply stays available
  until a save succeeds. A template file that could not be written completely is removed and reported, so the
  next plan lists it to add again. The unit script templates say that the `SelectableComponent` goes under the
  `Components` child with `root_entity` set to the unit.
- **Scene templates retry a failed input-action save (#461).** When saving `project.godot` fails, the input
  actions the module added are taken back, so the next new map adds them again.
  `add_missing_input_actions()` on the scene templates editor module is now public and returns the error. A
  failed template save removes the files it had already written.
- **Debug dock errors in the editor (#476).** In the editor a node whose script is not a tool script
  (`SimulationFacade`, `SimulationDriver`, `GridNavigationBackend`) is a placeholder without methods, and the
  dock called it on every refresh and stopped there. `DebugDockModel.discover()` now reports such a source as
  null and lists it under `editor_only`, and its panels say `No data: <type> runs only in the game.`
  CI opens a check scene and the sandbox, movement and combat demos in a headless editor with
  `tools/ci/check-editor-scenes.sh`.
- **Website links and diagrams.** 120 of the 249 links between English pages (and the same share in Portuguese)
  returned 404 on the published site: a suffixless relative link such as `./navigation` resolved one level too deep
  under the exported trailing-slash URLs. Links now name their source file, so Fumadocs maps them to the page in the
  reader's language, and `tools/ci/check-docs.py` rejects the suffixless form. The two C4 diagrams on the C4 model
  page (overlapping labels) are now flowcharts, and `C#` in Mermaid labels no longer cuts the label at the `#`.
- **Suppression edge cases after #453 (#467).** `ProjectileSimulation.Step` sends its suppression reports once
  every projectile has advanced, so a `threshold_entered` handler (or a damage sink) that steps the simulation
  again no longer breaks the step, and a projectile being resolved cannot hit twice; `States` is rebuilt even when
  a sink throws, and no report of a projectile that ended is lost (a throwing suppression sink does not stop the
  others). A status effect handler that pins, recovers and pins an entity again before the queued
  applications run keeps the effect on it, and a `StatusEffectBridge` configured again never has an effect of its
  new configuration removed by suppression. An application `SuppressionBridge` requests while `configure()` ends
  the old effects is refused (`NotConfigured`) instead of leaving its modifier behind.
- **An item queued from a completion listener holds its population once (#444).** When a `production_completed`
  or `item_completed` listener queued into the emptied queue, `ProductionQueue.Advance` started that item a second
  time and reserved its population twice, so one reservation stayed with an empty queue.
- **Area damage measures to the extent of a target (#447).** A blast's radius check, falloff, `max_targets`
  cap and reported distance use the nearest point of each target's extent, 0 inside it, so a blast on the wall
  of a building damages it. Give `AreaDamageBridge` the extents with the new `set_target_extents(radii, sizes)`
  after `set_targets()`; projectile blasts routed to it follow. A C# source whose broad phase knows centres only
  sets the new `AreaDamage.MaxTargetExtent` to widen its query. Targets without an extent keep their distances.
- **A custom combat effect scene waits for its first play (#438).** `CombatFx2D` and `CombatFx3D` stop each
  slot's particle nodes before the scene enters the tree and keep it hidden until it is played, so pooled scenes
  no longer burst at start-up. A scene with a wrong root is reported once and the kind keeps its built-in look,
  including the 3D destruction light flash.
- **`StatusEffectBridge.configure()` leaves no modifier behind (#439).** While it ends the effects of the earlier
  configuration, each still emits `effect_ended`, but what those handlers request is dropped (`apply` returns
  `NotConfigured`) instead of running in the system about to be replaced, where its modifier stayed in the set.
- **Adding an entity prints nothing (#443).** `BaseEntity._ready()` no longer prints a leftover
  `Calling framework BaseEntity::_ready` debug line for every `UnitEntity` and `BuildingEntity` that enters the tree.
- **`AreaScatter3D`'s navigation filter works in the editor and with a late grid (#440).** `NavigationGridResource`
  and `NavigationGridRuntime` are tool classes, so the editor places the same cover as the game. A grid that
  arrives after `_ready` fills the filtering layers once, and keeps what `clear_area()` removed before it.
  CI checks the editor result with `tools/ci/check-area-scatter-editor.sh`.
- **A resource's collected and depleted events carry its entity ID.** A `CollectableComponent` is ready
  before its `ResourceEntity` or `ResourceEntity2D` registers, so it bound a process-local ID and every event
  carried that as its subject. The entity now calls the new `refresh_node_id()` once it has an ID; the amount is kept.
- **A weapon change keeps the running cooldown (#385).** Setting a weapon property of `AttackComponent`
  (`damage`, `attack_range`, `cooldown`, ...) no longer makes the unit ready at once: `AttackBridge.configure`
  keeps its `AttackModel`, and setting `AttackModel.Profile` keeps `CooldownRemaining`. When the cooldown value
  itself changes, the remaining time is scaled by new / old, so the progress stays the same; a cooldown of 0
  makes the attacker ready. Attribute-bound cooldowns follow the same rule: `AttackSystem.Tick(attacker, model,
  delta)` (new) and `TryAttack` rescale the running cooldown to the evaluated value (`AttackModel.Rescale`).
  `AttackModel.ResetCooldown()`, `AttackBridge.reset_cooldown()` and `AttackComponent.reset_cooldown()` end a
  cooldown on purpose.
- **3D edge scrolling with a scaled interface (#381).** `CameraController` compared the mouse position (canvas
  units) with the viewport size in pixels, so with a stretch mode or a content scale factor other than 1 it
  scrolled too early or drifted all the time. It now uses the viewport's visible rectangle, through
  `CameraEdgeScroll.direction`, the edge test it shares with `CameraController2D`. `CameraController` gains
  `edge_direction(mouse_position, viewport_size)` and `edge_scroll_enabled`; its margin is now capped at a quarter
  of the smaller viewport side, as in 2D.
- A click on the interface no longer changes the selection (#383). `SelectionManager` reads the `select`
  press in `_unhandled_input` instead of polling `Input`, so a press a control handles is ignored. After a
  press on the world, the box follows the pointer over controls and the release ends the drag over a
  control or outside the window. Its `_process` is gone: a game that turned processing off to work around
  this can drop that. `CommandManager` already read `command` in `_unhandled_input`; a test now covers it.
- **Orthographic zoom in `CameraController` (#382).** `zoom_to` animates `size` when the camera is orthographic
  and `fov` in perspective, as before; `zoom_speed`, `min_zoom` and `max_zoom` are in that unit. The start zoom
  is clamped to the limits. A zoom step ends the one still running, so quick wheel steps no longer fight. With an
  orthographic camera, `centering_position` and the minimap footprint are covered by tests.

## [0.1.0] - 2026-12-24

First tagged release. Nothing was released before it, so there are no compatibility shims (ADR-027). Where the old `components/`, `managers/`, and `states/`
scripts live now is in the [migration notes](website/content/docs/reference/migration.mdx).

### Highlights

- A reusable RTS addon for **Godot 4.8 .NET**, in 2D and 3D: navigation, movement and formations, a
  fixed-tick simulation with snapshots, fog of war, combat, economy, construction, selection and
  commands, built from catalogued contracts and modules you can replace one at a time.
- A C++20 native extension for the hot paths, with the C# implementations as the fallback.
- Gameplay rules a game needs on top: typed damage and armor classes, target layers, area damage, line
  of fire, target acquisition with unit stances, attack-move and hold, population caps, rally points,
  match rules (victory and defeat), and units with height in 3D (air, water and ground domains).
- 5,000 units within the tick budget on the shared build VM (headless).
- An API reference, runnable tutorials, and a launcher of 2D and 3D feature demos.

### Supported platforms

- **Addon:** Godot 4.8 .NET on .NET 10, in a 2D or 3D project. The native extension ships for Linux
  x86_64, Windows x86_64, and macOS universal (x86_64 and arm64); elsewhere the C# kernels run.
- **Demo builds:** `cohors-demo-0.1.0-linux-x86_64.zip`, `cohors-demo-0.1.0-windows-x86_64.zip`, and
  `cohors-demo-0.1.0-macos-universal.zip`, the three desktop export presets. No console, mobile, or
  web export is built or supported.

### Install

- **Zip:** unzip `cohors-0.1.0.zip` into the root of a Godot 4.8 .NET project, so that
  `addons/cohors/plugin.cfg` exists.
- **Asset Library:** once the Cohors entry is approved, open the *AssetLib* tab in the editor, search
  for *Cohors*, and install it; it installs the same `addons/cohors/` folder.
- Then build the C# assembly once and enable *Cohors* under *Project > Project Settings > Plugins*.
  Details: [Install the package](docs/release.md#install-the-package) and the
  [install tutorial](website/content/docs/tutorials/index.mdx).

### Added

Navigation:

- A navigation backend contract with a `NavigationProfile`, Godot navmesh backends for 2D and 3D, a
  chunked grid with an editor bake from collision and navmesh, runtime per-chunk obstacle updates, A*
  and Dijkstra, a cached flow field, and navigation debug overlays. See
  [Navigation](website/content/docs/systems/navigation.mdx).
- Movement domains (ground, water, air, ...) with one navigation backend per domain, used by `MovementSystem`.

Movement:

- A movement backend with steering and avoidance stages, `MovementSystem` as the only owner of unit
  movement, `FormationLayout` as an authorable Resource, and group formation slot assignment. See
  [Movement](website/content/docs/systems/movement.mdx).

Simulation:

- `SimulationWorld` with a fixed tick, SoA entity storage with an ID allocator, a double-buffered
  `SnapshotBuffer` with dirty IDs, a spatial hash with batch queries, and determinism-friendly rules
  with replay tests. See [Simulation and presentation](website/content/docs/systems/simulation-and-presentation.mdx).
- Generic task lifecycle and scheduler, and queued, interruptible unit orders.
- A C++20 native extension (pathfinding, flow fields, spatial hash, steering, grid visibility) for
  Linux, Windows, and macOS, with equivalence tests against C#; the C# implementations run when it
  cannot load. The tick tier is chosen from measurement (ADR-028).
- **Scale report (M7-05).** 5,000 and 10,000 units measured for the simulation tick and the 2D/3D
  MultiMesh presentation on the shared build VM (headless): tick p95 32.2 ms at 5k (budget 33.3 ms) and
  76.0 ms at 10k (report only). Frame cost, GC, and the reference hardware are not yet measured. Console
  support is **deferred**: no console export was validated.
  [Report](docs/performance/scale/README.md).

Vision:

- A vision backend with grid visibility (C# and native), `VisionManager` on that backend, an
  ID-based minimap, height-aware 3D line of sight, and 2D/3D parity tests with an overlay. See
  [Vision](website/content/docs/systems/vision.mdx).
- **Minimap camera (#312).** Left click or drag on the minimap centres the camera
  (`CameraController` or `CameraController2D`) on that point, the minimap outlines the camera
  footprint, and `minimap_to_world` converts back from minimap coordinates.

Gameplay:

- Combat: a damage model and damageable component, attack, targeting, and range rules, projectiles
  split into simulation and presentation, line-of-fire, cover, and terrain queries, and a shared
  environment geometry snapshot.
- Economy: resources and collectables, generalized resource sources with salvage, harvesting as a
  task, and logistics network connectivity and flow.
- Units and teams: squads and group membership, abilities, attributes and modifiers, status effects,
  team-level modifiers and capability slots, unlocks and prerequisites, transactional upgrades,
  ownership and capture, containment and garrisons, and control points with capture progress. See
  [Gameplay](website/content/docs/systems/gameplay.mdx), [Upgrades](website/content/docs/systems/upgrades.mdx),
  [Ownership](website/content/docs/systems/ownership.mdx), and [Logistics](website/content/docs/systems/logistics.mdx).
- **StateMachine (#21).** A state can pass `StateData` with `state_transitioned`; `StateMachine` adds
  `get_current_state_name()` and `get_previous_state_name()`, matches state names case-insensitively in
  `transition_to` as in `get_state`, and no longer prints on every transition.

Construction:

- Building placement and the construction-site lifecycle, and construction and production queues as
  a module. See [Building placement and construction](website/content/docs/systems/construction.mdx).
- **Build sidebar (#14).** `ConstructionSidebar`, a Command & Conquer style `Control`: queue a building,
  watch its progress, then place it with a ghost checked by `ConstructionBridge.preview()`; cancel with
  right click or Escape.

Selection and commands:

- Selection by `EntityId` with selection events, a command queue with a command Resource and a
  validator seam, and selection and commands on snapshots and the spatial index. See
  [Commands and selection](website/content/docs/architecture/commands-and-selection.mdx).
- **Control groups (#310).** `ControlGroups` and `SelectionManager.control_groups`: Ctrl+0–9 saves the
  selection, 0–9 recalls it, and a second press within 0.3 s centres the camera on the group
  (`center_on` on `CameraController` and `CameraController2D`). The keys are the `control_group_<digit>`
  and `control_group_save_<digit>` input actions. Groups keep the team's live units and buildings and
  are pruned on use. See [Commands and selection](website/content/docs/architecture/commands-and-selection.mdx#control-groups).
- **Queued waypoints (#311).** Shift + right click (the `queue_order` input action) appends a move to
  the selected units' orders instead of replacing them. `RouteMarkers2D` and `RouteMarkers3D` draw the
  selected units' routes.

Presentation:

- Presentation adapters by `EntityId`, a MultiMesh presentation backend for 2D and 3D, a 2D camera,
  and a dimension-aware input and raycast seam.
- **Combat effects (#314).** `CombatFx2D` and `CombatFx3D`: pooled muzzle flash, tracer, impact,
  destruction, and damage smoke effects, hidden in the fog for teams that cannot see them.
  `AttackComponent` emits `attack_performed(target, applied)`.

Editor and docs:

- The `addons/cohors` addon: core contracts, entities, and feature modules for 2D and 3D, with the C#
  simulation sources and the GDScript editor glue; `ModuleSpec` and `ModuleRegistry` with validation,
  `GameEvent` and `EventChannel`.
- Editor module registration, inspectors, and validation, and a debug dock with profiler overlays for
  navigation, vision, movement, and the tick.
- **Path scatter (#46).** `PathScatter3D`, a map-authoring `@tool` node: place copies of a scene along
  a `Path3D` by spacing or count, aligned to the path, with seeded random yaw, offset, and scale and an
  optional ground snap; the copies regenerate when the path changes, and **Bake** keeps them as plain
  nodes. See [Map authoring](website/content/docs/systems/map-authoring.mdx).
- **Documentation (M7-03).** An [API reference](website/content/docs/reference/api/index.mdx) of every
  public GDScript and C# type with its contract and event IDs, and runnable
  [tutorials](website/content/docs/tutorials/index.mdx) for install, a first 2D or 3D scene, units,
  selection and orders, navigation, vision, and economy and production.
  `tests/gdscript/test_tutorials.gd` runs the tutorial code in 2D and 3D, and `tools/ci/check-docs.py`
  checks that the reference lists every public type and signal, names no type that does not exist, and that documentation links resolve.
  The units tutorial has a "My new unit does not move" checklist (#48).
- Feature demos in 2D and 3D under `godot/demo/`, found by the launcher from each folder's
  `demo_entry.tres` (#300), including combat and squads (#307) and projectiles (#318), and a CC0
  model kit used by the 3D demos (#315, #316).

Release:

- Release package `cohors-0.1.0.zip` and Windows, Linux, and macOS demo builds.
- A rolling **development build** (`dev` pre-release, `<version>-dev.<N>`) after every merge to `main`
  that changes the addon or the demos. See [docs/release.md](docs/release.md#two-channels).
- Attack-move and hold position (#340): `Command.ATTACK_MOVE` (move to a point, engaging enemies met on the way,
  then go on) and `Command.HOLD` (stop and hold until the next order), validated like MOVE (attack-move) and STOP
  (hold), queueable with Shift and carried to simulated units in the same order batch (`SimulationFacade.submit_move_orders`
  takes one `kinds` entry per row). The world gets `SimCommandKind.AttackMove` and `Hold` orders and the `Engage` /
  `Resume` commands, which suspend an active attack-move and continue it from where the unit stands; all go through
  the command log, so a replay repeats them. `UnitStanceState.OrderMode` (`UnitOrderMode`) overrides the stance for
  the order's life; `AttackMoveDriver` turns acquisition decisions of attack-moving simulated units into engagements,
  and `TargetAcquisitionBridge.set_order_mode` (`UnitStances.Order`) is the GDScript face. Input: the `attack_move`
  (A, held during a right click) and `hold_position` (H) InputMap actions (`CommandManager.attack_move_action`,
  `hold_action`). Route markers draw attack-move legs in their own colour. The simulation demo takes both orders
  (select-all moves to Ctrl + A). See `docs/orders.md`.
- Match rules (#345): `MatchRules` holds teams in alliances and one `IDefeatCondition` per team
  (`KeyEntitiesDestroyed(tag)`, `AllEntitiesDestroyed`). Deaths reported with `ReportDestroyed` are applied at
  `Commit(tick)`, which checks only the teams that lost an entity and emits `TeamDefeated` and, once,
  `MatchEnded(winners)`; the last alliances falling on the same tick are a draw. `MatchRulesBridge` is the
  GDScript face; the combat demo shows victory or defeat. See `docs/match-rules.md`.
- Movement reads attributes (#342): `MovementSystem.bind_attributes(attributes, max_speed_key,
  max_acceleration_key)` makes each unit's `MovementProfile` `max_speed` (and optionally `max_acceleration`)
  the base for its modifiers in an `AttributeBridge`, read once per tick per unit, so slows, roots (speed 0,
  the order is kept) and speed buffs work without game wiring. `MovementAttributes` (C#) resolves the limits;
  `MovementBackend.bind_attributes`, `resolve_limits` and `integrate_limited_2d` / `integrate_limited_3d`
  carry them; `UnitMover.max_speed` is the effective speed. Units without attributes are unchanged. The
  movement demo gets a slow (S) and a root (R). See `docs/movement.md` ("Speed modifiers").
- Damage types and armor classes (#337): one damage resolver for every damage path. `DamageSystem.Apply(in
  DamageRequest)` (attacker, target, raw amount, `DamageTypeId`, `DamageSourceKind`) calls the optional
  `DamageSystem.Resolver` (`IDamageResolver`) once, before the damage model, for attacks, projectile hits,
  abilities and area damage. `DamageTypeMatrix` / `DamageTypeMatrixResolver` is the shipped table
  (multiplier per damage type and armor class, one rounding, minimum damage), `DamageTypeMatrixResource` its
  GDScript form. Armor classes live in `DamageSystem` (`Register(..., armor)`, `SetArmorClass`).
  `AttackProfile.DamageType`, `ProjectileSpec.DamageType`, `AttackComponent.damage_type`,
  `ProjectileData.damage_type`, `DamageableComponent.damage_types` / `armor_class`,
  `AbilityDefinition.DamageType` (used by `DamageBoltEffect`). Without a resolver,
  damage is unchanged. See `docs/combat.md`.
- Target-layer masks (#338): a weapon only engages the layers in `AttackProfile.TargetLayers`
  (`TargetLayerMask`: ground, water, air, structure, game layers 8-31; all by default) and an entity target
  outside it fails with `AttackFailure.TargetLayer` (`target_layer`), before range. `TargetState.Layer`
  carries the target's `TargetLayer` (ground by default); Node entities report it through `TargetLayers.of`
  (a unit's `NavigationProfile.domain`, `structure` for buildings). `AttackComponent.target_layers`,
  `AbilityDefinition.TargetLayers`, `AbilitySpec.TargetLayers` and the `target_layers` ability definition key
  apply the same check to projectile launches and abilities. See `docs/combat.md`.
- Population capacity (#343): `PopulationLedger` (`PopulationModule` in GDScript) counts per team the capacity
  its entities provide (capped at a hard maximum, 200 by default) and the population they cost. Production
  checks it when an item would start, not when it is queued: an item that does not fit holds the queue as
  `ProductionStatus.PopulationBlocked` (`Blocked` event, `production_blocked`, `GameEvents.PRODUCTION_BLOCKED`)
  until it fits; it reserves on start and releases on cancel. `ProductionItem.Population`,
  `ProductionQueue`/`ProductionSystem` ledger arguments, `ProductionComponent.use_population(module, team)` and
  `request(..., population)`, `population_changed` and `GameEvents.POPULATION_CHANGED`. The base-builder demo
  shows the counter. See `docs/production.md`.
- Production rally points and exit positions (#344): `ProductionComponent` holds a rally point (a ground
  position or an entity target: `set_rally_point`, `set_rally_target`, `clear_rally`, `get_rally`,
  `rally_changed`) and finds the first free cell around its `footprint_size` through `placement_world` (the
  placement adapter). A selected `BuildingEntity` takes its rally from the `command` action (right-click)
  through `CommandManager`; `RouteMarkers.set_rally` draws it with the waypoint marker. The base-builder demo
  spawns on the exit cell and sends units to the rally. See `docs/production.md`.
- Area damage (#341): `AreaDamage.Apply(in AreaDamageRequest)` damages the entities in a circle around a
  point (edge inclusive) with a falloff (`None`, `Linear`, or an `AreaFalloffCurve`), a team filter
  (`EnemiesOnly` / `All`), target layers and a maximum number of targets (the nearest). Targets are damaged
  in `EntityId` order, each through one `Area` `DamageRequest` (so the damage resolver runs once per target),
  and the hits are returned as `AreaDamageHit` events. Candidates come from an `IAreaTargetSource`
  (`AreaTargetTable` is the plain form). `ProjectileSpec.Blast` makes a projectile splash on impact through
  the simulation's `IAreaDamageSink` (`ProjectileSimulation(targets, damage, area)`, `Spawn(..., sourceTeam)`);
  `AreaDamageEffect` is the ability effect. GDScript: `AreaDamageBridge`, `ProjectileData.blast_*`,
  `ProjectileSimulationBridge.set_area_damage` / `spawn_blast`. The combat demo fires an arcing shell with
  splash. See `docs/combat.md`.
- Height in the simulation (#350): each `SimulationWorld` unit has a height above the plane, set by its
  `SimUnitProfile` (`SimDomain` ground, water or air, and an air `Altitude`) in
  `CreateUnits(positions, profiles)`. Air units keep their altitude; ground and water units follow the
  navigation grid's elevation. `TryGetHeight`, `SimulationSnapshot.Heights`, the state hash and
  `SimulationReplay.Run(config, units, profiles, log, ticks)` include it. `SimulationFacade.create_units(positions,
  domain, altitude)`, `SimulationSnapshot.get_heights()` (GDScript), and `SnapshotBufferPresentation` (a
  `PresentationSnapshot` over `MultiMeshFeed.get_presentation_states()`) so Node adapters place 3D units at
  their height. See `docs/simulation.md` and `docs/simulation-snapshot.md`.
- Projectiles hit in 3D (#353): a travelling projectile moves in a straight 3D line to the target and an
  arcing shell keeps its arc in the simulation (launch height to target height, plus `ArcHeight`). A hit is
  the step's path coming within `HitRadius` of the target's position, height included: shots climb to
  aircraft at altitude, a shot under an aircraft does not hit it, and a shell hits where its arc comes down.
  Projectiles carry the weapon's target-layer mask (`ProjectileSpec.TargetLayers`, #338); a target outside it
  ends the flight as `ProjectileOutcome.TargetLayer` (`"target_layer"`) without damage. Area damage measures
  distance in 3D (`AreaDamageRequest.Height`, `TargetState.Height`): a blast centres on the impact point, so
  an air burst hits aircraft and a ground blast does not reach them. The projectiles demo adds an aircraft.
  See `docs/projectiles.md`.
- Target acquisition and unit stances (#339): `TargetAcquisition` picks a target for a unit without an order:
  the live enemies within a radius from the spatial index (`ISpatialIndex.QueryRadius`, uncapped), on a layer of
  the weapon's `TargetLayers`, that the unit's team sees (`ITeamVisibility`; `VisionBackendVisibility`,
  `TeamVisibility.All`), ranked by an `ITargetPriority` (default `NearestTargetPriority`: nearest, ties by
  `EntityId`). `UnitStanceState` holds a stance (`Aggressive`, `Defensive`, `Hold`, `Passive`), the acquisition
  radius, leashes and an anchor; `Update` keeps a valid target, re-scans only on the unit's scan ticks
  (`ScanIntervalTicks`, 10 by default), returns fire on `NotifyAttacked`, and returns a `StanceDecision`
  (`Idle`, `Attack`, `Chase`, `Return`). GDScript: `TargetAcquisitionBridge` (one `step` per tick for every unit;
  visibility fails closed until `reveal_all` or `set_vision`) and `UnitStances`. Node units: `AttackComponent.stance`
  (passive by default), `acquisition_radius`, `leash`, `defensive_leash` and `acquisition` (a `TargetAcquisitionFeed`,
  one `step(entities, tick)` per tick); the component attacks what it acquires and emits
  `acquisition_move_requested` / `acquisition_stopped` for the host's movement, and a hit unit returns fire. The combat demo's red guards
  hold and a sentry acquires and chases Bravo. Local benchmark `target_acquisition` (2,000 units). See
  `docs/combat.md`.

### Changed

- **Breaking (#299).** The older C# bridges now expose snake_case names to GDScript, like the rest of the
  addon: `AbilityRuntimeBridge`, `AttributeBridge`, `AttackBridge`, `CoverBridge`, `DamageModelBridge`,
  `LineOfFireBridge`, `ProjectileSimulationBridge` (including `Count` → `count`) and `FrameworkInteropProbe`
  methods, and the `ProductionModel` (`queued`, `started`, `progress`, `completed`) and `SimulationDriver`
  (`stepped`) signals. No aliases are kept; the full old → new list is in the
  [migration notes](website/content/docs/reference/migration.mdx#breaking-changes-snake_case-bridge-names).
- **Breaking (#313).** `VisionManager` builds one fog image and uploads it only when the fog changes.
  Use `get_fog_image_texture()` (or `get_fog_image()`) instead of `get_fog_texture()`, and
  `explored_alpha` instead of `fog_circle_color`, `shroud_circle_color`, and
  `texture_units_per_world_unit`. See [docs/vision.md](docs/vision.md).
- The prototype `components/`, `managers/`, and `states/` scripts are replaced by the core, entity,
  and feature modules; the [migration notes](website/content/docs/reference/migration.mdx) map each
  old path to its replacement.
- **Breaking:** snapshot schema v2 (#350): `SnapshotBuffer` appends `height` and `prev_height`;
  `SnapshotEntity` gains a trailing `Height` (default 0), `SnapshotView.Interpolate` returns `(X, Y, Height)`,
  and the 3D MultiMesh origin y is the interpolated height (it was 0). `MultiMeshFeed.set_units` takes a
  seventh `heights` array (pass an empty one for height 0), and `SimulationDriver.create_units` takes `domain`
  and `altitude`. No schema v1 reader is kept.

- **Breaking:** `ProductionComponent.production_completed` is now `(scene, exit: Vector2, rally: Dictionary)`
  and the `PRODUCTION_COMPLETED` payload adds `exit_position` and `rally` (#344). Add the two parameters to
  connected handlers.

- **Breaking:** `IProjectileDamageSink.Apply(target, amount, source)` is now `Apply(in DamageRequest)`.
  Implement the new signature, or pass a `DamageSystem` (it implements the sink).
- **Breaking:** the `ProjectileSimulationBridge` damage sink callable takes a fourth argument,
  `damage_type: StringName` (`&""` for untyped). Add the parameter to your sink and pass it to
  `DamageableComponent.apply_damage(amount, source, damage_type, DamageableComponent.DamageSource.PROJECTILE)`.
- `ProjectileSimulationBridge.spawn` and `DamageModelBridge.apply_damage` are unchanged and untyped; the
  typed forms are the new `spawn_typed` and `apply_typed_damage`. `DamageableComponent.apply_damage` gains
  optional `damage_type` and `kind` arguments.
- **Breaking:** `DamageSystem.Apply(target, amount[, source])` is replaced by `Apply(in DamageRequest)`.
- **Breaking:** `AbilityLibraryBridge.effect_requested` gains a last `damage_type: int` argument
  (`AbilityDefinition.DamageType`); add it to connected handlers.
- **Breaking:** `AttackBridge.configure` takes a fifth argument, the target-layer mask
  (`TargetLayers.ALL` keeps the old behaviour), and `AttackBridge.check` a last one, the target's layer id
  (`TargetLayers.of(target)`).
- **Breaking:** `AbilityRuntimeBridge.set_target_states` takes six floats per target; the sixth is the
  target-layer id (`TargetLayers.of(node)`, `TargetLayers.GROUND` for the old behaviour).
- **Breaking:** `IProjectileTargetView.TryGetPosition(id, out position)` is now
  `TryGetTarget(id, out position, out layer)`; return `TargetLayer.Ground` for the old behaviour (#353).
- **Breaking:** `ProjectileSimulationBridge.set_targets` takes a third argument, the `TargetLayers` ids
  (`PackedInt32Array()` for all ground), and `spawn_typed` / `spawn_blast` a last one, the target-layer mask
  (`TargetLayers.ALL` for the old behaviour). `ProjectileData.spawn` gains an optional `target_layers`.
- **Breaking:** `AreaDamageBridge.set_targets` takes a fifth argument, the heights (`PackedFloat32Array()` for
  all 0), and `apply` takes the centre's height after `center` (`0.0` in 2D) (#353).
- `ProjectileSpec.Speed` is along the 3D path for travelling projectiles; `HitRadius` is a 3D distance. In 2D,
  or a flat 3D world where launcher and target share one height, travelling projectiles resolve as before;
  arcing shells now hit where their arc comes down instead of within `HitRadius` on the ground.
- `ProductionQueue.IsProducing` (and `is_producing()`) is true only while the head item has started; a
  population-blocked queue holds items but is not producing. Without a population ledger nothing changes.

### Removed

- **Breaking (#313).** The fog `SubViewport`s (`combined_viewport`), the blur overlay, the Revealer,
  and `VisionManager.get_explored_image()` and `get_visible_image()`.
- The prototype `Signals` autoload and its unused controller wiring (M1-11).

### Fixed

- `CombatFx3D` draws its particles at their own size. The billboard material dropped the particle scale, so
  every particle was one metre wide.
- The first segment of a route marker stays attached to the moving unit (#323).
- The 3D sandbox fog covers the whole ground and the soldiers see 10 m, so the fog no longer hides
  almost everything (#329).
- The construction sidebar redraws only when its state changes, not every frame (#309).

### Known limitations

- Desktop builds and macOS libraries are **not code signed and not notarized**: Windows SmartScreen
  warns on the first run, and macOS Gatekeeper blocks the first launch (right-click *Open*). See
  [docs/release.md](docs/release.md#known-gaps).
- The macOS demo is exported on Linux and has not been run on Apple hardware by the pipeline.
- At 10,000 units the tick p95 (76.0 ms) is over the 33.3 ms budget; frame cost, GC, and the reference
  hardware are not measured yet.
- The editor plugin registers no node types yet (`plugin_types.gd` is empty).
- No console, mobile, web, or store builds.

[Unreleased]: https://github.com/rluders/cohors/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/rluders/cohors/releases/tag/v0.1.0
