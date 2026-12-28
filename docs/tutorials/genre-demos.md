# Genre demos: base builder (M6-07) and combat and squads (M6-08)

Two small examples that show the M6 modules working together. They live in `godot/demo/base_builder/`
and `godot/demo/combat/`, run in 2D and 3D from one script set each (`dimension` is the only difference
between a pair of scenes, except that each base-builder scene also sets its matching `catalog`:
`base_builder_catalog_2d.tres` makes a `Node2D` footman, `base_builder_catalog_3d.tres` a `Node3D` one), and are **examples built on the public API, not framework internals**.
`demo/common/genre/demo_view.gd` holds the only dimension-specific code (markers, camera); the combat
demo's overlay also draws per dimension.

## Mapping to genre references

| Genre reference | Demo | Public modules used |
|---|---|---|
| Base builder (place, harvest, produce, rally) | `base_builder` | `CollectableComponent` + `EconomyModule` stock (C-17, E-05), `PopulationModule` (#343), `ProductionComponent` (C-18, E-06) with exit cell and rally point (#344), `Catalog` / `CatalogEntry` and `request_entry` (#405), research through `request_item` and `UpgradeModule` over an `AttributeBridge` (#444), `RouteMarkers2D` / `RouteMarkers3D`, `HudContext` + `ResourceBar` (#412), `ControlGroupBar` and `ProductionQueue` over a `SelectionManager` and a `CommandManager` (#414) |
| Squads, abilities, mixed melee and ranged fire (form up, attack, destroy) | `combat` | `SquadRegistryBridge` / `SquadBridge` (C-19), `FormationLayout` (C-11), `AttackBridge` and `DamageableComponent` (C-16), `ProjectileSimulationBridge` + `ProjectilePresenter` (M6-03), `AbilityLibraryBridge` / `AbilityBridge` (C-19), E-03/E-04 on `EventChannel` |

`godot/demo/combat/README.md` maps each combat mechanic to the reference styles of plan/09 §4.

## Rules the demos keep

- No access to a framework member that starts with an underscore; `tests/gdscript/test_genre_demos.gd`
  scans the demo scripts for it.
- No demo keeps its own squad list: squads are `SquadBridge` handles, and orders go to the squad.
- Time advances through a fixed `step()`, so a run repeats and the smoke tests run headless.
- Nothing was added to the addon for the demos.

## Smoke tests

`tests/gdscript/test_genre_demos.gd` runs the base-builder loop in 2D and 3D: place, harvest, pay, queue,
produce (and deplete, cancel with refund). `tests/gdscript/test_combat_demo.gd` runs the combat scenario in
2D and 3D: formation and attack orders per squad, melee, projectile and ability damage, the ability's
cooldown, leader succession, the overlay, and the destroyed target.

## Extension points added by #211

The three gaps found while building the first demos are closed, and the combat demo uses all three.

1. **Squads and abilities from GDScript.** `SquadRegistryBridge` / `SquadBridge`, `AbilityLibraryBridge` and
   `AbilityBridge` wrap `SquadRegistry`, `Ability` and `AbilityLibrary` and turn the `Squad*`/`Ability*` events
   into signals. `demo/squads/` (M9-01) and `demo/combat/` (M6-08) use them.
2. **2D combat.** `DamageableComponent` accepts any owner that meets the minimal entity contract, so a
   2D entity works; the combat demo's units carry one in both dimensions.
3. **Entity contract.** `entity_id`, `team` and a `Components` node, documented in
   `docs/components.md` and checked by `BaseComponent.is_entity()`.

## Scope: M6-07 and M6-08

The issue text of #116 (base builder plus squad skirmish) was wider than the execution plan, which splits
the work into M6-07 (economy and production demo) and M6-08 (combat and squads demo). PR #210 delivered a
squad skirmish under M6-07 as the first cut of M6-08; M6-08 (#307) replaced it with `demo/combat/`, which
covers everything the skirmish showed (formation, attack order, damage taken on both sides, destroyed
target) through the squad surface, and adds projectiles, an ability and the debug overlay.
