# Runtime Warning and Signal-Wiring Baseline

**Snapshot:** 2026-12-12  
**Scope:** source inspection for M0-06; not a runtime test report.

## Evidence boundary

The 2026-12-12 monorepo audit inspected source and configuration but did not
launch Godot, boot the demo, or capture runtime logs. Therefore this note does
not claim that a warning was reproduced during execution. It records the
signal-wiring paths visible in source and identifies the runtime evidence
still needed. Update this baseline when the demo is run with the pinned editor.

## Signal connections in the current source

| Location | Source observation | Follow-up |
|---|---|---|
| `addons/cohors/core/rts_controller.gd`, `_ready()` | The base controller connects `SelectionManager.units_selected` and `CommandManager.command_issued` to its handlers when they are not already connected. If either connection already exists, it calls `push_warning()` with an “already connected” message. | M1-11 replaces the legacy signal wiring with the selection and command channels. Capture actual logs before that migration; do not treat the guarded warning branch as a reproduced warning. |
| `demo/common/scripts/rts_controller.gd`, `_ready()` and `connect_events()` | The demo subclass overrides `_ready()` without calling `super._ready()`. Its `connect_events()` body is `pass`; the former `units_selected` and `command_issued` connection calls remain commented out. | The demo subclass does not invoke the base controller's connection setup through this override. M1-11 is the canonical planned cleanup of these dead connections. |

### Planning cross-reference

The M0-06 issue's agent note says M1-10 removes the dead
`units_selected`/`command_issued` connections. The canonical
[M1 execution plan](planning/execution/M1-contracts.md) assigns removal of
those connections to **M1-11** (“Retire the empty Signals autoload and legacy
selection groups”). This note follows the canonical execution plan; reconcile
the issue note if it is edited later. M0-06 does not change code.

## Runtime warnings

Captured on 2026-12-14 with Godot 4.8-stable .NET by booting the prototype 3D scene
(`demo/sandbox/sandbox_3d.tscn`, formerly `demo/game.tscn`) headless for five frames
(`tests/gdscript/test_demo_launcher.gd`, M0-11). The 2D sandbox and the launcher boot with no errors
or warnings.

| Message | Reproduce | Origin | Owner |
|---|---|---|---|
| `ERROR: NavigationServer navigation map query failed because it was made before first map synchronization.` | Boot `sandbox_3d.tscn` (headless or in the editor); a prototype unit queries its `NavigationAgent3D` path on its first frames. | pre-existing prototype behaviour | M3-02 (Node-unit movement replaces the prototype move state) |

Record new warnings in the same form: exact message, scene and steps, pre-existing or introduced,
owning task. Runtime warning remediation stays with the owning implementation tasks.
