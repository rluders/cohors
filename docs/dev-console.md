# Developer console (#403)

An in-game console that puts a running game into the state a test needs (resources, a unit at the cursor,
the map revealed, production finished, a faster tick) without temporary code in a demo script. Unlike the
[debug dock](debug-dock.md) it runs in the game and it writes, but only through the modules' public API.

Code: `godot/addons/cohors/debug/dev_console.gd` (`DevConsole`: registry, parser, completion, history,
bindings, log), `debug/dev_console_commands.gd` (`DevConsoleCommands`: the framework's commands, one
`register_*` per module), `debug/dev_console_overlay.gd` (`DevConsoleOverlay`: the UI). Tests:
`godot/tests/gdscript/test_dev_console.gd`, and the base-builder acceptance in `test_genre_demos.gd`.
User guide: [website/content/docs/systems/dev-console.mdx](../website/content/docs/systems/dev-console.mdx).

## Rules

- **No reach-around.** A handler calls what gameplay calls: `EconomyModule.deposit` / `withdraw`,
  `PopulationModule.add` / `remove`, `DamageableComponent.apply_damage`, `ProductionComponent.finish` (the
  queue's own `advance` by the time the head item still needs), `ConstructionBridge.contribute_batch` (as the
  builder `DevConsoleCommands.CONSOLE_BUILDER`), `VisionManager.reveal_fog` / `observing_team`. The module's
  own signals and events report the change.
- **Spawning stays the game's.** As for `PRODUCTION_COMPLETED`, the framework never instantiates a unit:
  `register_spawn` takes the game's spawner and a cursor callable.
- **Time is a clock contract.** `register_time` takes any object with `set_time_scale`, `get_time_scale`,
  `set_paused`, `is_paused` and `advance_ticks(count)`. `SimulationDriver` has them (`TimeScale` multiplies the
  frame delta fed to the fixed-step accumulator, still capped by `MaxCatchUpSteps`; `advance_ticks` steps the
  world and emits `stepped` once, so production and vision that follow the driver step too). A game with its
  own fixed step, like the base-builder demo, implements them.
- **`pop` is a provider.** The console sets a capacity by adding one `PopulationModule` provider per team
  (index `POPULATION_INDEX + team`, generation 1) for what the team's own providers lack; it never edits the
  ledger. A capacity below what the providers give is refused.
- **Every line is recorded.** The log, the output (`print_to_output`) and `GameEvents.CONSOLE_COMMAND` (E-12,
  domain `debug`) on `events`. Running the recorded `line`s again through `execute()` repeats a session; there
  is no replay system yet to listen to it.
- **The toggle key is a position.** `DevConsoleOverlay.toggle_key` is compared with `physical_keycode` (with
  `keycode` when the event has no physical key, as in tests), so the default is the key left of 1 on every
  layout (#505). The toggle event is handled before the line sees it; the character the key types can still
  come later (a dead key's with the next key, or as IME text, which bypasses `_input`), so until the line first
  changes after opening, a leading copy of that character is dropped.
- **The log scrolls, it never clips.** The overlay's log is a `RichTextLabel` with `scroll_following` holding
  the whole log (up to `DevConsole.log_size`), `visible_lines` lines of its theme font high, so the newest line
  is on screen with any font size and when answers wrap, and the wheel scrolls back through a long `help`
  (#506). A `Label` of a fixed height dropped the last lines once the text was taller than it.
- **`cooldowns` is a hook.** Cooldowns live in several systems (attack rules, the ability runtime) with no
  common switch, so the game passes what `cooldowns on|off` does.

## Release exports

`DevConsole.is_available()` is `OS.is_debug_build()` or the project setting `cohors/debug/console_in_release`
(declared by the plugin, off by default and not stored in `project.godot` while off). A release export is
not a debug build, so it has no console: `DevConsoleOverlay` builds no UI and disables input, and its console
refuses every line. The scripts still ship (demo scenes reference them), but they are inert.
`test_a_release_build_has_no_console_unless_the_project_setting_enables_it` checks the gate and that the
shipped project leaves the setting off.
