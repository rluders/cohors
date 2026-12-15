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
