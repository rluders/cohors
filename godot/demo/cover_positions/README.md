# Cover positions

Technical feature scenes for finding and reserving positions in cover (#452). They are not a game.

| Scene | Shows |
|---|---|
| `cover_positions_2d.tscn` | six units, low walls, a tall block, a main threat (red) and a flank threat (orange) on the (x, y) plane |
| `cover_positions_3d.tscn` | the same on the (x, z) plane with box meshes |

Each unit submits one search to `CoverBridge.submit()`; `CoverBridge.process()` runs two searches per tick and
claims each unit's best cell, so no two units share one. A unit must stay within weapon range of the main threat and
see it from its fire height (1.2) over the low walls (top 0.8), while its crouched body (0.6) stays hidden from both
threats. Every 20 ticks each unit calls `check_claim()`; a claim whose exposure rises above 0.25 is released and the
unit searches again. Units turn green when they hold a protecting claim.

**Controls:** left click moves the flank threat; right click destroys a wall cell or builds a low wall. Walking is
the demo's own `AStarGrid2D`; weights, the exposure limit and the speed live in `cover_positions_demo.gd`. See
`docs/combat.md`.
