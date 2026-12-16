class_name MultiMeshCapacity
extends RefCounted
## Capacity policy shared by the 2D and 3D MultiMesh backends (M4-05).
##
## The instance buffer is fixed-size between growths: it starts at INITIAL and doubles (power of two)
## when the live count exceeds it, up to MAX_INSTANCES. It never shrinks, so steady-state updates do
## not resize anything. Entities beyond the cap are not rendered and are reported as dropped.

## Documented maximum instances per backend (matches MultiMeshBatchWriter.MaxInstances).
const MAX_INSTANCES := 65536
const INITIAL := 256
## Approved memory budget per instance across the MultiMesh buffer, the C# staging array and the
## packed copy handed to the engine (3D: 3 x 64 B, 2D: 3 x 48 B). Asserted by tests and benchmark.
const BUDGET_BYTES_PER_INSTANCE_3D := 256
const BUDGET_BYTES_PER_INSTANCE_2D := 192


## Smallest capacity >= `needed` that the policy allows, starting from `current`.
static func grown(current: int, needed: int, max_instances: int = MAX_INSTANCES) -> int:
	var cap := maxi(current, INITIAL)
	while cap < needed and cap < max_instances:
		cap *= 2
	return mini(cap, max_instances)
