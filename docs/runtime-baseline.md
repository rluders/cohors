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
| `addons/rts_framework/core/rts_controller.gd`, `_ready()` | The base controller connects `SelectionManager.units_selected` and `CommandManager.command_issued` to its handlers when they are not already connected. If either connection already exists, it calls `push_warning()` with an “already connected” message. | M1-11 replaces the legacy signal wiring with the selection and command channels. Capture actual logs before that migration; do not treat the guarded warning branch as a reproduced warning. |
| `demo/scripts/rts_controller.gd`, `_ready()` and `connect_events()` | The demo subclass overrides `_ready()` without calling `super._ready()`. Its `connect_events()` body is `pass`; the former `units_selected` and `command_issued` connection calls remain commented out. | The demo subclass does not invoke the base controller's connection setup through this override. M1-11 is the canonical planned cleanup of these dead connections. |

### Planning cross-reference

The M0-06 issue's agent note says M1-10 removes the dead
`units_selected`/`command_issued` connections. The canonical
[M1 execution plan](planning/execution/M1-contracts.md) assigns removal of
those connections to **M1-11** (“Retire the empty Signals autoload and legacy
selection groups”). This note follows the canonical execution plan; reconcile
the issue note if it is edited later. M0-06 does not change code.

## Runtime warnings

No Godot runtime warning log was available in the source-level audit, and the
demo was not executed for this documentation task. Consequently, there are no
additional runtime warning messages that can be responsibly listed as
reproduced facts here.

When the pinned editor/demo boot is available, capture the complete output and
record each warning with:

- exact message and source location;
- scene and steps needed to reproduce it;
- whether it is pre-existing or introduced by the run;
- the owning milestone/issue that will resolve it.

Do not suppress or fix warnings in M0-06. Runtime warning remediation remains
with the owning implementation tasks (M1 for the signal-wiring cleanup and
other issues as assigned).
