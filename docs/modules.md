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
`enter(plugin)`, `exit(plugin)`, and for 2D viewport drawing `handles(object)`,
`forward_canvas_draw_over_viewport(overlay)` and `forward_canvas_gui_input(event)`, which `plugin.gd`
forwards to every entered module) listed in `editor/editor_modules.gd`. `plugin.gd` enters them through
`EditorModuleRegistry`, which skips a module that is already entered, so reloading the plugin never
duplicates an inspector or dock; `_exit_tree` exits them in reverse. A project turns one off with the
project setting `cohors/editor/<id>` set to `false`.

| Editor module | Adds |
|---|---|
| `inspectors` | A warnings box above `ModuleSpec`, `NavigationProfile`, `FormationLayout`, `MovementProfile`, `Catalog`, and `MapDefinition` in the inspector. Nodes keep `_get_configuration_warnings`. |
| `module_graph` | A read-only *Cohors Modules* bottom panel: inputs, outputs, dependencies (missing ones marked), backends (selected one in brackets), enabled state, and every problem. |
| `project_setup` | **Project > Tools > Cohors: Set up project...** (#395): a dialog with the plan of `CohorsProjectSetup` (`editor/project_setup.gd`): the missing Cohors InputMap actions with default keys, the recommended settings with their current values, the C# project and build, and optionally the folder layout and the script templates in `editor/script_templates/<BaseClass>/`, copied to `res://script_templates/`. Apply adds only what is missing and saves `project.godot`. |
| `gizmos` | Viewport gizmos (#397) for the selected entity: attack range, acquisition radius and leash coloured by stance; vision radius, cone and (3D) eye height; building footprint cells, exit cell and rally point; formation slots of the scene's `CommandManager.formation`; projectile blast radius. 3D: one `EditorNode3DGizmoPlugin` per kind, each toggled in *View > Gizmos*; 2D: drawn over the viewport, toggled from the *Cohors Gizmos* toolbar menu. Dragging the range handle sets `attack_range` and the rally handle `ProductionComponent.rally_offset`, one undoable action each. Shapes come from `CohorsGizmoGeometry` (plain functions, tested in `tests/gdscript/test_editor_gizmos.gd`). |

The inspector, the panel, and the headless command all call `CohorsValidation` and read the same
Resources the runtime uses; none of them instantiates a scene. Problems are the registry's own
messages (missing dependency, cycle, disabled dependency, unknown backend) plus an enabled module
that lists backends but selects none. `FormationLayout` is checked through its C# generator and is
reported as "not checked" on a build without .NET. A `MapDefinition` (#404) is checked against its
navigation grids (on the ground grid: starts on walkable cells, every start reaching every other start
and its nearest spawn of each resource type, no spawn off the grid; on each other domain's grid: the
starts that stand on it reach each other, with no resource check) and its scene's saved start markers; the scene is loaded, never
instantiated, and the grid checks are skipped with a warning without .NET.

```sh
"$GODOT" --headless --path godot --script res://addons/cohors/editor/validate_project.gd -- [--require-setup] [res://a.tres ...]
```

Without arguments it validates the built-in modules and every supported `.tres`/`.res` under `res://`
(skipping `addons/` and dot-directories), prints the module graph and each problem in a stable order,
and exits `1` on any error. It also prints the project setup checks of `CohorsProjectSetup.problems()`
(a missing Cohors input action, a recommended setting still at the engine default, a missing or unbuilt
C# project) as warnings, or as errors with `--require-setup`; it never changes the project.
`validate_modules.gd` stays as the module-only form and uses the same code.
Tests: `tests/gdscript/test_editor_validation.gd`, `tests/gdscript/test_project_setup.gd`.

Setup rules: an action that exists is never touched, whatever its keys; a setting is set only while it
still has the engine default (a different value is listed as *keep*); a folder or template file that
exists is left alone; `apply` re-checks each item, so nothing that appeared after the plan is
overwritten, and nothing is ever removed.

### Manual inspector check

In the editor with the plugin enabled, for each of `ModuleSpec`, `NavigationProfile`,
`FormationLayout`, and `MovementProfile`: create a `.tres`, select it, confirm the box above the
properties says *Cohors: no problems*; then break one value (a dependency on a missing id, `cell_size`
0, `spacing` 0, a negative separation radius) and confirm a coloured line with the same text the
headless command prints. Open *Cohors Modules*, add a spec with a missing dependency, press *Refresh*,
and confirm it is marked `(missing)` and listed under the problems. Disable and re-enable the plugin
and confirm there is one *Cohors Modules* tab and one warnings box.
