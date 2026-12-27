# Modules (C-05)

A module (selection, commands, vision, combat, and so on) declares what it consumes, what it
produces, what it requires, and which backend it runs on. The `ModuleRegistry` checks those
declarations. It is **declarative**: it never creates modules or backends and is not a service
locator. Backends are named here and instantiated by their own tasks (M2, M3).

## `ModuleSpec`

`addons/cohors/core/modules/module_spec.gd`, a Resource you can save as `.tres`:

| Field | Meaning |
|---|---|
| `id` | stable `StringName`, unique within a registry |
| `display_name`, `description` | for people and editor tools |
| `inputs` / `outputs` | event and command names consumed / emitted (see [events.md](events.md)) |
| `dependencies` | IDs of required modules |
| `backends`, `backend` | the named implementations, and the selected one |
| `enabled` | whether the project uses the module |
| `config` | optional module-specific Resource |

## `ModuleRegistry`

`addons/cohors/core/modules/module_registry.gd`, a Node: put one in a scene and list the specs in
`specs`, or call `register(spec)` yourself.

- **Rejects** duplicate IDs, empty IDs, and `null`.
- `validate()` returns every problem as `{severity, module, other, message}`:
  - a missing dependency (error), naming both modules;
  - an enabled module that depends on a disabled one (warning);
  - an unknown selected backend (error);
  - a dependency cycle (error), reported **once** as `a -> b -> c -> a`.
- `active_ids()` lists the enabled modules whose dependencies are all active, in dependency order,
  never in registration order. Modules in a cycle are never active. `set_enabled(id, value)` changes
  the set.
- **Events (E-10):** when `events` is set to an `EventChannel`, the registry emits `MODULE_REGISTERED`
  on each registration and `MODULE_WARNING` for each rejection or problem. The `module_registered`
  and `module_warning` signals carry the same news.
- **Editor:** `_get_configuration_warnings` shows the problems of the exported `specs` on the node.

## Built-in modules

`BuiltinModules.specs()` describes the modules shipped today: selection, command, vision,
construction, combat, and resource. All of them run on the `prototype` backend. The specs are
descriptions only and change no behaviour.

## Headless validation

```sh
"$GODOT" --headless --path godot --script res://addons/cohors/core/modules/validate_modules.gd -- [res://path/to/spec.tres ...]
```

It registers the built-in specs plus any spec paths given, prints each problem, and exits `1` when
any problem is an error. CI runs it on the built-ins.
Tests: `tests/gdscript/test_module_registry.gd`.

## Editor modules, inspectors, and project validation (M7-01, C-21)

Editor features are `EditorModule` subclasses (`addons/cohors/editor/editor_module.gd`: `id()`,
`enter(plugin)`, `exit(plugin)`, and for viewport drawing and input `handles(object)`,
`forward_canvas_draw_over_viewport(overlay)`, `forward_canvas_gui_input(event)` and
`forward_3d_gui_input(camera, event)`, which `plugin.gd` forwards to every entered module) listed in `editor/editor_modules.gd`. `plugin.gd` enters them through
`EditorModuleRegistry`, which skips a module that is already entered, so reloading the plugin never
duplicates an inspector or dock; `_exit_tree` exits them in reverse. A project turns one off with the
project setting `cohors/editor/<id>` set to `false`.

A module that returns a `Control` from `main_screen_page()` (title `main_screen_title()`, icon
`main_screen_icon()`) gets a tab in the *Cohors* main screen (#410). The registry adds the pages in
module order to one `TabContainer` and frees them in `exit_all`; `plugin.gd` puts that container in an
`EditorDock` in `DOCK_SLOT_MAIN_SCREEN` and adds no dock when no module has a page. It does not use
`_has_main_screen()`, which Godot 4.8 deprecates: that path wraps the children of
`get_editor_main_screen()` in an `EditorDock` it never frees, so every plugin disable leaked one.
Tests: `tests/gdscript/test_editor_main_screen.gd`.

| Editor module | Adds |
|---|---|
| `inspectors` | A warnings box above `ModuleSpec`, `NavigationProfile`, `FormationLayout`, `MovementProfile`, `Catalog`, and `MapDefinition` in the inspector. Nodes warn through `_get_configuration_warnings`; the quick fixes they offer (`get_configuration_fixes()`, #398) get a *Cohors quick fixes* box of undoable buttons at the top of their inspector (`NodeQuickFix`). |
| `module_graph` | A read-only *Cohors Modules* bottom panel: inputs, outputs, dependencies (missing ones marked), backends (selected one in brackets), enabled state, and every problem. |
| `project_setup` | **Project > Tools > Cohors: Set up project...** (#395): a dialog with the plan of `CohorsProjectSetup` (`editor/project_setup.gd`): the missing Cohors InputMap actions with default keys, the recommended settings with their current values, the C# project and build, and optionally the folder layout and the script templates in `editor/script_templates/<BaseClass>/`, copied to `res://script_templates/`. Apply adds only what is missing and saves `project.godot`. |
| `gizmos` | Viewport gizmos (#397) for the selected entity: attack range, acquisition radius and leash coloured by stance; vision radius, cone and (3D) eye height; building footprint cells, exit cell and rally point; formation slots of the scene's `CommandManager.formation`; projectile blast radius. 3D: one `EditorNode3DGizmoPlugin` per kind, each toggled in *View > Gizmos*; 2D: drawn over the viewport, toggled from the *Cohors Gizmos* toolbar menu. Dragging the range handle sets `attack_range` and the rally handle `ProductionComponent.rally_offset`, one undoable action each, also with a component selected: Godot gives 3D handles only to the selected node, so then the gizmo draws markers and the module drags them through `forward_3d_gui_input` (#477). Shapes come from `CohorsGizmoGeometry` (plain functions, tested in `tests/gdscript/test_editor_gizmos.gd`). |
| `damage_matrix` | The damage matrix grid in the inspector of every `DamageTypeMatrixResource` (#409); see [combat.md](combat.md#the-damage-matrix-grid-in-the-inspector-409). |
| `overview` | The **Overview** page of the Cohors main screen: the module rows above plus every problem `validate_project.gd` reports, read when the page is first shown and on **Refresh**. |
| `data_table` | The **Data** page of the Cohors main screen (#411): one table of every `CatalogEntry`, `BuildingDefinition` or `AbilityDefinition` in the project; see [The Data table](#the-data-table-411). |

The inspector, the panel, and the headless command all call `CohorsValidation` and read the same
Resources the runtime uses; only the headless command instantiates scenes, for their node warnings. Problems are the registry's own
messages (missing dependency, cycle, disabled dependency, unknown backend) plus an enabled module
that lists backends but selects none. `FormationLayout` is checked through its C# generator and is
reported as "not checked" on a build without .NET. A `MapDefinition` (#404) is checked against its
navigation grids (on the ground grid: starts on walkable cells, every start reaching every other start
and its nearest spawn of each resource type, no spawn off the grid; on each other domain's grid: the
starts that stand on it reach each other, with no resource check) and its scene's saved start markers; the scene is loaded, never
instantiated, and the grid checks are skipped with a warning without .NET.

```sh
"$GODOT" --headless --path godot --script res://addons/cohors/editor/validate_project.gd -- [--require-setup] [res://a.tres res://b.tscn ...]
```

Without arguments it validates the built-in modules and every supported `.tres`/`.res` under `res://`
(skipping `addons/` and dot-directories), prints the module graph and each problem in a stable order,
then the configuration warnings of every node of every `.tscn` under `res://` (same skips; #398), each
an error with the source `path:NodePath`, and exits `1` on any error. A scene is instantiated but never
enters the tree, so no `_ready` runs. Paths after `--` replace the scan (`.tscn` as scenes, the rest as
resources). Addon prefabs (`fog_of_war.tscn`, `minimap.tscn`) are left out: they are wired where they
are instanced. It also prints the project setup checks of `CohorsProjectSetup.problems()`
(a missing Cohors input action, a recommended setting still at the engine default, a missing or unbuilt
C# project) as warnings, or as errors with `--require-setup`; it never changes the project.
`validate_modules.gd` stays as the module-only form and uses the same code.
Tests: `tests/gdscript/test_editor_validation.gd`, `tests/gdscript/test_project_setup.gd`,
`tests/gdscript/test_node_warnings.gd` (one test per node rule, the quick fixes with undo, and no warning
in any demo scene or scene template).

Setup rules: an action that exists is never touched, whatever its keys; a setting is set only while it
still has the engine default (a different value is listed as *keep*); a folder or template file that
exists is left alone; `apply` re-checks each item, so nothing that appeared after the plan is
overwritten, and nothing is ever removed.

### The Data table (#411)

`DataTableModel` (`editor/data_table_model.gd`) is the table without the UI; `editor/modules/data_table_page.gd`
draws it. Decisions:

- **Rows.** The scan is `validate_project.gd`'s walk (`CohorsValidation.find_files`, skipping the same
  directories) over every `.tres`/`.res`. A row is the file's resource or a built-in sub-resource of it (the
  entries inside a `Catalog`); external resources are rows of their own file, so nothing is listed twice.
- **Columns.** `CatalogEntry`: id, name, kind, one `Cost: <type>` column per resource type any entry names
  (an empty cell removes the type), time, population, requires, hotkey, then read-only scene stats.
  `BuildingDefinition`: key, size, required work, passive work. `AbilityDefinition`: id, cooldown, range,
  target rule, amount, damage type, target layers. Every table ends with a read-only **File** column
  (`file_label`: the owner file's name, plus `(in <catalog>.tres)` when a catalog in another file lists the
  entry; the tooltip has the full `resource_path`), which sorts and filters like the others. Enum and flag
  names come from the property's hint. The page gives each column a minimum width that fits its title and
  widest cell, capped at 240 px times the editor scale.
- **Refresh and redraw.** Any change to the undo history (`version_changed` and `history_changed`: a
  table edit, an inspector edit, undo, redo) queues one `refresh()` and redraw. `refresh()` walks the
  scanned resources again without reloading them, so the rows, the catalogs that list each entry, the
  cost columns, and the cached problems and scene stats follow the resources: an entry removed from a
  `Catalog` leaves the table (so it cannot be edited unreachable), and one added to it appears. Filtering
  and sorting only redraw from that data. A redraw keeps the selected cell when its resource and column
  are still shown, and cells take keyboard focus one by one (`Tree.SELECT_SINGLE`).
- **No second data format (M7-01).** `set_cell` sets the resource's own property as one undo action. The
  page passes the editor's `EditorUndoRedoManager`, which marks the resource unsaved; the editor's save
  writes the owner `.tres` (a sub-resource's file). The model never saves.
- **Scene stats are read-only (v1).** `DamageableComponent` (health, armor class) and `AttackComponent`
  (damage, range, cooldown, damage type) are read from the entry's `PackedScene` `SceneState` (the first
  node whose script extends the component, over the script's defaults; instanced scenes too), never by
  instancing it. Overrides on editable children of an instanced scene are not read.
- **Problems per row.** An entry row shows its share of `Catalog.get_warnings()` for every scanned `Catalog`
  that lists it, at the index it has there now (looked up by identity, so a reordered catalog stays right).
  One `CohorsValidation.validate_catalog_entries` pass per catalog serves every row until the next
  `refresh()`. Every entry on a `requires` cycle is flagged: the cycles `get_warnings()` reports through it,
  or else the shortest cycle through it (the walk reports one back edge per cycle: with `a` requiring `b`
  and `c`, `b` requiring `a` and `c` requiring `b`, it reports only `a -> b -> a`, and `c` gets
  `c -> b -> a -> c`). `requires` naming the empty id matches an entry without an id, as `has_entry(&"")` does. Other rows show
  `CohorsValidation.validate_resource`, which has no rules for the definitions yet.
- **Clean install (#370, #371).** The C# definitions are detected by script path and read with `get`/`set`.

Tests: `tests/gdscript/test_data_table_model.gd`.

### Manual inspector check

In the editor with the plugin enabled, for each of `ModuleSpec`, `NavigationProfile`,
`FormationLayout`, and `MovementProfile`: create a `.tres`, select it, confirm the box above the
properties says *Cohors: no problems*; then break one value (a dependency on a missing id, `cell_size`
0, `spacing` 0, a negative separation radius) and confirm a coloured line with the same text the
headless command prints. Open *Cohors Modules*, add a spec with a missing dependency, press *Refresh*,
and confirm it is marked `(missing)` and listed under the problems. Disable and re-enable the plugin
and confirm there is one *Cohors Modules* tab and one warnings box.
