# Downed and rescue demo (#455)

| Scene | What it shows |
| --- | --- |
| `downed_2d.tscn` | three blue soldiers, a medic and a red turret on the (x, y) plane; `Node2D` visuals and an overlay label |
| `downed_3d.tscn` | the same on the (x, z) plane with boxes and `Label3D` names; same script, same ticks |

The launcher entry is "Downed and rescue". The scene plays itself; there are no controls.

## The scenario

Every soldier is a `UnitEntity2D` / `UnitEntity` with a `DamageableComponent` (40 health) and a `DownedComponent`:
120 ticks to bleed out, 60 ticks of rescue work, back with half its health, rescue range 1.2. The demo steps every
`DownedComponent` itself (`auto_step` off) from one fixed `step()`, so 2D and 3D play the same ticks.

1. **Down, not destroyed.** The turret has three shells. At ticks 30, 50 and 70 it fires 45 damage at the first
   soldier that is alive and targetable (`DownedComponent.is_targetable`: a downed soldier is not a target by
   default). Each shot takes a soldier's health to 0: it lies down (`ENTITY_DOWNED`), and its bleed-out timer starts.
2. **Rescue.** The medic walks to the first downed soldier in list order. `check_rescue` answers `out_of_range` until
   it is close enough; then `begin_rescue` starts the work and the soldier's timer stops. After 60 ticks the soldier
   stands up with 20 health (`ENTITY_RESCUED`, `rescued` signal) and falls back.
3. **Lost.** While the medic still works on Bravo, Charlie's timer runs out: `ENTITY_DESTROYED` comes once, with
   `cause` `bled_out`, and its `other` (the killer) is the turret that put Charlie down.

The overlay lists each soldier's health, or how many ticks it has left and the rescue progress
(`get_ticks_left`, `get_rescuer`, `get_rescue_progress`), and one line per rescue and loss.

`downed_demo.gd` holds no downed arithmetic: the timer, the rescue work, the health a soldier comes back with and the
single destruction come from `DamageableComponent` and `DownedComponent` (the C# `DamageModel`). The demo only moves
the units in straight lines and decides whom the medic helps.

Out of scope here, and in the framework: animation, dragging and stretchers. How a downed unit looks belongs to the
game; the demo only turns it on its side.

## Smoke test

`tests/gdscript/test_downed_demo.gd` plays the scenario headless in 2D and 3D: three soldiers go down, Alpha and
Bravo are rescued by the medic with 20 health, Charlie bleeds out with the kill for the turret, `ENTITY_DESTROYED`
comes exactly once, and both dimensions produce the same outcomes on the same ticks. The framework tests are in
`tests/gdscript/test_downed_component.gd` and `tests/csharp/DownedStateTest.cs`.
