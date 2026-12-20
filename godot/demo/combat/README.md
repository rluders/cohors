# Projectile demo (M6-03)

| Scene | What it shows |
| --- | --- |
| `projectile_2d.tscn` | instant, travelling, and arcing projectiles resolved by the simulation; travelling and arcing ones are drawn as `Node2D` visuals, instant ones resolve in the same tick and are not drawn in flight |
| `projectile_3d.tscn` | the same with `Node3D` visuals (instant projectiles likewise not drawn); same script, same simulation |

Every 1.5 s a shooter fires one projectile of each kind at a moving target. Hits resolve in
`ProjectileSimulationBridge` at 30 Hz and reach the target's health through one damage callable; the
visuals only follow the simulation state.

## Line-of-fire demo (M8-08)

| Scene | What it shows |
| --- | --- |
| `line_of_fire_2d.tscn` / `line_of_fire_3d.tscn` | a shooter and two visible enemies: one behind a wall (blocked), one in the open (clear). Space destroys the wall; the shot opens at the next tick commit. Queries run as one batch (`LineOfFireBridge`); nothing applies damage |
