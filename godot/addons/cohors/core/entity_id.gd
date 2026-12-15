class_name EntityId
extends RefCounted
## EntityId (C-01, M1-01): an entity's identity as one 64-bit int, index plus generation.
##
## Layout (shared with C# RTSFramework.Core.EntityId and the future native core):
##   packed = (generation << 32) | index        index, generation: unsigned 32-bit
##   index 0xFFFFFFFF is the invalid sentinel; generation 0 is invalid; the first live generation is 1.
##   EntityId.INVALID = index 0xFFFFFFFF, generation 0.
##
## GDScript ints are signed 64-bit, so a packed ID with generation >= 0x80000000 is negative. Always
## read the halves through index_of() and generation_of(), which mask; never compare packed IDs with <
## or >. Equality (==) and hashing work as for any int, so IDs are safe Dictionary keys.
##
## An ID is a value, never an object: do not use Node instance IDs or ObjectID for identity; they are
## not stable across frames or worlds.

const INDEX_MASK := 0xFFFFFFFF
const INVALID_INDEX := 0xFFFFFFFF
const MAX_INDEX := 0xFFFFFFFE
const MAX_GENERATION := 0xFFFFFFFF
const FIRST_GENERATION := 1
const INVALID := 0xFFFFFFFF


static func pack(index: int, generation: int) -> int:
	return ((generation & INDEX_MASK) << 32) | (index & INDEX_MASK)


static func index_of(id: int) -> int:
	return id & INDEX_MASK


static func generation_of(id: int) -> int:
	return (id >> 32) & INDEX_MASK


static func is_valid(id: int) -> bool:
	return index_of(id) != INVALID_INDEX and generation_of(id) != 0


## The generation after `generation` when a slot is reused. On wrap it skips 0 and returns 1. A
## registry must not hand out a wrapped ID while an older holder of the same index and generation
## could still be live (M1-02 retires such slots).
static func next_generation(generation: int) -> int:
	var next := (generation & INDEX_MASK) + 1
	return FIRST_GENERATION if next > MAX_GENERATION else next


## "index:generation", or "invalid".
static func format(id: int) -> String:
	if not is_valid(id):
		return "invalid"
	return "%d:%d" % [index_of(id), generation_of(id)]


## The unsigned 16-digit hexadecimal form of the packed value, e.g. "0000000100000005".
static func to_hex(id: int) -> String:
	return "%08x%08x" % [generation_of(id), index_of(id)]
