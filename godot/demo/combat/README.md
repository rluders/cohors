# Combat and squads demo (M6-08)

| Scene | What it shows |
| --- | --- |
| `combat_2d.tscn` | two blue squads form up, take one attack order each, and destroy a guarded red target with melee strikes, projectiles (one an arcing shell with splash) and an ability, while red's units pick their own targets by stance; `Node2D` visuals and a canvas debug overlay |
| `combat_3d.tscn` | the same with `Node3D` visuals, range circles and target lines as 3D lines, and `Label3D` texts; same scripts, same modules. Rocks, wrecks and a barrier line from the demo model kit (`demo/common/assets/models/`) dress the edges, outside the arena; they have no collision and the units move in straight lines, so they change nothing in the scenario |

The launcher entry is "Combat and squads". The scene plays itself. The controls are the selection panel's
(step 11): click a card to select only that unit, Shift-click to remove it, Ctrl-click to select its kind, and
Space to select every live blue unit again. You can step in through the command card (bottom right, see
"Command card" below).

## The scenario

1. **Form up.** Alpha (4 melee units) and Bravo (3 ranged units) are squads of one `SquadRegistryBridge`.
   The demo orders each **squad** to a `FormationLayout` grid around its anchor (`SquadBridge.issue_move`);
   the squad fans the order out as one `move_requested` per live member.
2. **Attack.** When every member stands on its slot, each squad gets one attack order on the red target
   (`SquadBridge.issue_attack`), fanned out as `attack_requested`. No unit is ordered on its own.
3. **Melee and projectile damage.** Alpha closes in and strikes through `AttackBridge` (range, team and
   cooldown) and the target's `DamageableComponent`. The target is a building with a 3 x 3 footprint
   (`TARGET_FOOTPRINT`, the unit's `target_size`, #380): range is measured to its nearest point, so Alpha's blades
   (reach 1.5) land from beside its wall, where the centre is out of reach, and Bravo stops 7 from the wall. Bravo stays at range and fires travelling projectiles:
   `ProjectileSimulationBridge` resolves the hits at 30 Hz and applies them through one damage sink that calls
   the target's `DamageableComponent`; `ProjectilePresenter` only draws them. The two red guards hit back at
   the nearest blue unit in their range (they hold their post, see step 10).
4. **Ability with a cooldown.** Bravo's current leader holds the "bolt" slot of an `AbilityRuntimeBridge`
   (20 energy damage, range 9, 3 s of fixed steps between casts, hostile entities only). While Bravo attacks,
   the demo submits a cast every step and ticks the bridge with the step. The bridge refuses the cast with
   `out_of_range` while Bravo approaches and `on_cooldown` between casts (counted from `drain_results`). An
   accepted cast runs the demo's handler, which damages the target. If the leader falls, the squad elects the
   next one and the slot goes with the leadership (`remove_owner`, `grant`), keeping its remaining cooldown
   (`set_cooldown_remaining`).
5. **Typed damage (#337).** Every unit's `DamageableComponent` shares one `DamageTypeMatrixResource`
   (damage types `blade`, `kinetic`, `energy`; armor classes `light`, `heavy`). The red target is `heavy`:
   Alpha's blades (5) land as 3, Bravo's kinetic arrows (4) as 3 and the energy bolt (20) as 30 (half-up
   rounding, at least 1). The guards and the blue units are `light` and take raw damage. Melee strikes, the
   projectile sink and the bolt handler pass the damage type and source kind to `apply_damage`.
6. **Area damage (#341).** Bravo's last unit fires an arcing shell instead of arrows (`ProjectileData` with
   `blast_radius` 4.5 and a linear falloff, kinetic, 8 damage). On impact `ProjectileSimulationBridge` hands the
   hit to an `AreaDamageBridge` (`set_area_damage`), which reads the same live units (`set_targets` with ground
   positions, teams and layers, and `set_target_extents`, #447, so distances reach the target's footprint) and damages every red unit within 4.5 of the target, in `EntityId` order, through
   its own sink (`DamageableComponent.apply_damage` with `DamageSource.AREA`): the target takes the full 8
   (6 after heavy armor), the guards about 2.8 away take 3. Alpha's melee units stand inside the blast but are
   blue, and an enemies-only blast spares them.
7. **Energy shield (#378).** The red target carries a `ShieldComponent` next to its `DamageableComponent`: 40
   points in the `plasma` armor class, 5 per second after 3 s without a hit. Hits drain it before health. Against
   plasma, blades do full value, arrows half (4 -> 2) and the energy bolt double (20 -> 40, enough to break it
   alone). The hit that breaks it carries its unabsorbed share on to the heavy armor. Melee keeps hitting, so it
   rarely comes back during the fight. The demo ticks the shield with its fixed step; the overlay draws a blue
   shield bar from `get_fraction()` and the top label counts what it absorbed and how often it broke and came
   back (`DAMAGE_ABSORBED`, `SHIELD_BROKEN`, `SHIELD_RESTORED` on the combat channel).
8. **Destroyed target.** The target's `DamageableComponent` emits `ENTITY_DESTROYED` (E-04) once; the demo
   hides it and the scenario ends (`scenario_completed`). A fallen blue unit leaves its squad through
   `SquadRegistryBridge.notify_destroyed`.
9. **Match end (#345).** A `MatchRulesBridge` holds the match: blue (alliance 0) is defeated by elimination, red
   (alliance 1) when its key entity, the target tagged `hq`, is destroyed. Every `ENTITY_DESTROYED` is reported
   and one `commit` per step checks the teams that lost a unit. When the target falls a centered banner reads
   **VICTORY**; if every blue unit fell first it would read **DEFEAT**. No menus.
10. **Idle units respond (#339).** Red has no orders: a `TargetAcquisitionBridge` picks its targets. The demo
   pushes the live units with `set_targets` (the same table as the area damage) and calls `step` once per tick.
   The two guards stand in the `hold` stance: they fire at the nearest blue unit in weapon range and never move.
   A sentry (pink) stands `aggressive` at (3, 6) with a 6-unit acquisition radius and a 4-unit leash: when Bravo
   comes within reach it acquires the nearest Bravo unit, chases it into range and hits it, keeps that target while
   it is valid, and walks back to its post when the blue units leave its leash after the target falls. Every hit on
   a red unit is reported with `notify_attacked` (return fire). The demo has no fog, so it calls `reveal_all`.
11. **Selection panel (#413).** Every unit gets its `EntityId` from an `EntityRegistry` and carries a
   `SelectableComponent`, and blue's `SelectionManager` starts with every blue unit selected. A `HudContext` at the
   bottom left holds a `SelectionPanel` bound to the selection, the combat channel and the orders channel, with a
   small `Catalog` (one entry per kind: swordsman, archer, mortar, headquarters, guard, sentry; the icons are
   the add-on's editor icons) and a `kind_of` callable that reads the unit's `kind`. Seven units are selected,
   so the panel shows seven cards grouped by kind, each with a health bar. Select one and it shows its health,
   its order (`move`, then `attack`) and its target (`Headquarters`). The `SelectionManager` reads no input, so a
   click in the world selects nothing: the panel's cards and Space change the selection through `select_ids`.
   The units' pick colliders (see "Command card" below) serve the `CommandManager`'s targeting clicks only. A fallen blue unit leaves its card at once and the selection through `select_ids`.

## What to look at

The debug overlay draws, for every live unit: a health bar and `hp` text (and the target's shield bar and text), the attack cooldown (`atk`), the
attack range as a circle, red's stance (`hold`, `aggressive`), and a line to its current target (`-> UnitN`). Bravo's leader also shows the bolt
cooldown. The top label shows the phase, squad sizes, the target's health and the damage dealt by each path
(melee, projectile, ability) with the multiplier each type has against the heavy target, and the health the
shell's splash removed.

`combat_demo.gd` holds no squad list and does no combat arithmetic: membership and leaders come from the
squad registry, and every range, cooldown, health and death rule from the C# bridges. `combat_unit.gd` is
the entity node (`entity_id`, `team`, a `Components` child with the `DamageableComponent`), so the same
component serves 2D and 3D. `combat_overlay.gd` only reads public state.

**Combat effects.** A `CombatFx2D` or `CombatFx3D` (#314) listens on the combat channel and plays an impact
on every `DAMAGE_APPLIED`, a destruction burst (with a short light flash in 3D) on `ENTITY_DESTROYED`, and
looping smoke on any unit below 35% health until it dies. Bravo's shots get a muzzle flash, the bolt a muzzle
flash and a tracer, and a projectile that misses a puff where it ended. Every emitter is preallocated; turn
them off with the scene's `effects` export to compare frame times. The destruction burst is the demo's own
scene (#376), `effects/destruction_2d.tscn` / `effects/destruction_3d.tscn`: a blue-white plasma core and
sparks made of plain particles, set as `destruction_scene` with a longer `durations` entry. The presenter
instantiates it once per pool slot and restarts its particles on every kill.

**Battlefield marks.** A `BattlefieldMarks2D` or `BattlefieldMarks3D` (#377) listens on the same channel. When
the target falls it throws 12 red chunks from its whole footprint and height (`spread` 1, `start_height` 1.5) that
land and fade after 4 s, and leaves a crater; a fallen unit
throws 6 grey chunks and leaves a scorch. Each `CombatUnit` holds its `DebrisProfile` in `debris_profile`.
The marks fade after 30 s. Turn them off with the scene's `marks` export; the scenario plays out the same.

## Command card (#415)

The card reads the HUD's selection (`SELECTION_CHANGED` from the `SelectionManager`, the same one the
selection panel drives). It shows the four orders every blue unit takes (Move **M**, Stop **S**, Hold **H**,
Attack-move **A**) and, from `get_slots`, the abilities of the leading kind, the most numerous one. The bolt
belongs to Bravo's leader, an archer: Ctrl-click an archer's card in the selection panel to see it. It is
named, placed and given the hotkey **B** by an `ABILITY` entry of the HUD's catalog. Its cooldown sweep and
its "Cooling down" tooltip follow the bridge's `ticked`.

The units are registered in an `EntityRegistry`, and a `CommandManager` for blue reads the same selection.
Stop and Hold make the selection stand still. Move and Attack-move start targeting: the next left click sends
the selection to the ground point. Blue has no engagement on the way, so an attack-move walks like a move here. The bolt
also starts targeting: a left click on an enemy (each unit has a collider for picking, turned off when it
falls) submits a cast for the leader's slot. The cast is out of range until Bravo is within 9 of that enemy. A right click on an enemy
orders the selection to attack it. The demo has no ground collider, so a right click on the ground does nothing. The
next scripted squad order (the attack, once both squads
stand on their slots) replaces these orders.

## Mapping to the genre references (plan/09 §4)

These are mechanics references only; the demo ships no content from them.

| Reference style | Mechanic in this demo | Modules |
| --- | --- | --- |
| Company of Heroes | squads in formation that take one order together | `SquadRegistryBridge`, `SquadBridge`, `FormationLayout` |
| Dawn of War | squads with leaders and leader succession; a melee squad and a ranged squad | `SquadBridge.get_leader`, `notify_destroyed`, `AttackBridge` |
| League of Legends | an ability with range and cooldown, bound to one caster | `AbilityRuntimeBridge` |
| Command & Conquer | a guarded target destroyed by mixed melee and ranged fire | `DamageableComponent`, `ProjectileSimulationBridge` |

Cover, suppression, morale, directional armour, damage over time and AI opponents are out of scope. How a shield
looks (ripples, collapse) belongs to a game; the demo only draws a bar.

## Smoke test

`tests/gdscript/test_combat_demo.gd` runs the scenario headless in 2D and 3D: squad orders, all four damage
paths (the shell's splash hits the target and both guards and no blue unit), Alpha striking the building from outside its footprint and beyond its reach of the centre (#380), the heavy target's damage multipliers, the target's shield (absorb, break, regenerate after its delay), the ability's cooldown gaps, leader succession, the overlay texts, and the destroyed target, the victory banner, a defeat when every blue unit is destroyed, and red's stances: the sentry acquires a blue unit, hits it, stays within its leash and returns to its post; the guards never move. It also checks the command card (#415): its buttons for Bravo, Hold through the CommandManager, a bolt aimed by a click reaching the ability runtime, and the cooldown sweep.
It also plays the scenario with the battlefield marks on and off and checks that every tick, position, health,
damage total and event is the same.
`tests/gdscript/test_genre_demos.gd` checks that the scripts here touch no private framework member.

The projectile demo (M6-03) lives in `demo/projectiles/`; the line-of-fire demo (M8-08) lives in `demo/line_of_fire/`.
