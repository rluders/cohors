class_name ControlGroupBarModel
extends RefCounted
## What a ControlGroupBar shows (#414), without rendering: the ten control groups of the context's
## SelectionManager, each with its live member count and its kind (the most numerous kind of its members).
##
## Its source is `SelectionManager.control_groups_changed(digit)` only (#407): bind() reads the ten groups
## once, and after that a group is read again (`get_control_group`) only when its signal says it changed: a
## save or clear, a Node member that left the tree (died, despawned, freed) or left the team, or a pruned
## simulated unit. The model holds member ids only while it reads a group; it keeps counts and kinds, never
## a connection per member, so a member that goes away leaves nothing behind.
##
## Kinds: HudContext.kind_for() of each member (its `kind_of`, else the catalog entry whose scene made it).
## A group's kind is the one most of its members have; on a tie, the one its saved order lists first. The
## name and icon come from that kind's catalog entry (HudContext.kind_name(), entry.icon).
##
## Clicks (press()) act through the SelectionManager only: a click recalls the group
## (`recall_control_group`), a double click centres the camera on it (`center_on_control_group`), and Ctrl
## with a click saves the current selection as the group (`save_control_group`).

## One group's count or kind changed.
signal slot_changed(digit: int)
## Every group was read again (bind()).
signal slots_changed

const DIGIT_COUNT := ControlGroups.DIGIT_COUNT
## The kind of a member nothing else names (a simulated unit without `HudContext.kind_of`).
const DEFAULT_KIND := &"unit"

var context: HudContext

var _selection: SelectionManager
var _counts := PackedInt32Array()
var _kinds: Array[StringName] = []
var _breakdowns: Array[Dictionary] = [] # digit -> {kind: count}, in the order the group first lists each kind
var _reading := -1 # the digit being read, so a prune that signals during the read is not read twice
var _registry: EntityRegistry


func _init() -> void:
	_counts.resize(DIGIT_COUNT)
	_kinds.resize(DIGIT_COUNT)
	_breakdowns.resize(DIGIT_COUNT)
	_reset()


## Binds to `hud` (null unbinds) and reads the ten groups once. Returns false, with HudContext.require's
## warning, when the context has no selection (every slot then shows empty).
func bind(hud: HudContext, widget := "ControlGroupBar") -> bool:
	release()
	_reset()
	context = hud
	if hud == null:
		slots_changed.emit()
		return false
	var ok := hud.require(widget, [&"selection"] as Array[StringName])
	_selection = hud.selection
	if _selection != null:
		_selection.control_groups_changed.connect(_on_control_groups_changed)
		for digit in DIGIT_COUNT:
			_read(digit)
	slots_changed.emit()
	return ok


## Disconnects from the SelectionManager; the counts stay as they were.
func release() -> void:
	if _selection != null and is_instance_valid(_selection) and _selection.control_groups_changed.is_connected(_on_control_groups_changed):
		_selection.control_groups_changed.disconnect(_on_control_groups_changed)
	_selection = null
	_registry = null
	context = null


## The number of live members of group `digit` (0 for an empty or invalid digit).
func get_count(digit: int) -> int:
	return _counts[digit] if _valid(digit) else 0


func is_empty(digit: int) -> bool:
	return get_count(digit) == 0


## The kind most of the group's members have, or &"" for an empty group.
func get_kind(digit: int) -> StringName:
	return _kinds[digit] if _valid(digit) else &""


## The members of group `digit` per kind ({kind: count}, a copy), in the order the group first lists them.
func get_breakdown(digit: int) -> Dictionary:
	return _breakdowns[digit].duplicate() if _valid(digit) else {}


## The name of the group's kind (HudContext.kind_name()), or "" for an empty group.
func get_kind_name(digit: int) -> String:
	var kind := get_kind(digit)
	if kind.is_empty():
		return ""
	return context.kind_name(kind) if context != null else String(kind).capitalize()


## The icon of the group's kind (its catalog entry's icon), or null.
func get_icon(digit: int) -> Texture2D:
	var kind := get_kind(digit)
	if kind.is_empty() or context == null:
		return null
	var entry := context.entry_for(kind)
	return entry.icon if entry != null else null


## The count as the slot shows it: "" for an empty group.
func get_count_text(digit: int) -> String:
	var count := get_count(digit)
	return str(count) if count > 0 else ""


## "Group 3: 5 (3 Footman, 2 Archer). Click: select. Double-click: centre. Ctrl+click: save the selection."
## An empty group: "Group 3: empty. Ctrl+click: save the selection."
func get_tooltip(digit: int) -> String:
	if is_empty(digit):
		return "Group %d: empty. Ctrl+click: save the selection." % digit
	var parts := PackedStringArray()
	var breakdown := _breakdowns[digit]
	for kind: StringName in breakdown:
		parts.append("%d %s" % [breakdown[kind], context.kind_name(kind) if context != null else String(kind)])
	return "Group %d: %d (%s). Click: select. Double-click: centre. Ctrl+click: save the selection." % [
		digit, get_count(digit), ", ".join(parts)]


## A click on slot `digit`: with `ctrl`, saves the selection as the group; a `double_click` centres the camera
## on it (the first click of the pair already selected it); otherwise it selects the group. Returns what the
## SelectionManager call returned; false without a selection or for an invalid digit.
func press(digit: int, double_click := false, ctrl := false) -> bool:
	if _selection == null or not is_instance_valid(_selection) or not _valid(digit):
		return false
	if ctrl:
		return _selection.save_control_group(digit)
	if double_click:
		return _selection.center_on_control_group(digit)
	return _selection.recall_control_group(digit)


func _reset() -> void:
	_counts.fill(0)
	_kinds.fill(&"")
	for digit in DIGIT_COUNT:
		_breakdowns[digit] = {}


func _valid(digit: int) -> bool:
	return digit >= 0 and digit < DIGIT_COUNT


func _on_control_groups_changed(digit: int) -> void:
	if not _valid(digit) or digit == _reading:
		return
	_read(digit)
	slot_changed.emit(digit)


# Reads group `digit` once: its live members (a read may prune and signal again; _reading skips that) and kinds.
func _read(digit: int) -> void:
	_reading = digit
	var members := _selection.get_control_group(digit)
	_reading = -1
	var breakdown := {}
	for id in members:
		var member_kind := _kind_of(id)
		breakdown[member_kind] = int(breakdown.get(member_kind, 0)) + 1
	# The most numerous kind; a tie goes to the kind listed first (the dictionary keeps that order).
	var kind := &""
	var best := 0
	for member_kind: StringName in breakdown:
		if breakdown[member_kind] > best:
			best = breakdown[member_kind]
			kind = member_kind
	_counts[digit] = members.size()
	_kinds[digit] = kind
	_breakdowns[digit] = breakdown


func _kind_of(id: int) -> StringName:
	var node: Node = null
	if _get_registry() != null:
		node = _registry.resolve(id) as Node
	return context.kind_for(id, node, DEFAULT_KIND) if context != null else DEFAULT_KIND


func _get_registry() -> EntityRegistry:
	if _registry == null or not is_instance_valid(_registry):
		_registry = EntityRegistry.find_for(_selection) if _selection != null and _selection.is_inside_tree() else null
	return _registry
