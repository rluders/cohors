class_name CommandCardButton
extends RefCounted
## What one button of a command card shows and does (#415), as CommandCardModel builds it. Data only: the
## model fills it and keeps it up to date, the CommandCard scene draws it.

enum Source { ORDER, ABILITY, PRODUCTION }

## The order id, the ability id or the catalog entry id.
var id: StringName
var source: Source = Source.ORDER
var label := ""
var icon: Texture2D
var hotkey: Key = KEY_NONE
## (column, row) on the card.
var cell := Vector2i.ZERO
var enabled := true
## Why it is disabled ("" when enabled): the tooltip says it.
var reason := ""
## True when pressing it starts targeting (CommandManager.begin_targeting) instead of acting at once.
var targeted := false
## ORDER: the order. ABILITY: Command.ABILITY. PRODUCTION: &"".
var order_type: StringName
## PRODUCTION: the entry it queues.
var entry: CatalogEntry
## ABILITY: the target kind of the definition (AbilityRuntimeBridge: 0 none, 1 self, 2 entity, 3 point).
var target_kind := 0
## ABILITY: the remaining cooldown as a fraction of the full one (1 just used, 0 ready), for the sweep.
var cooldown := 0.0
## ABILITY: the charges left, or -1 when the ability has no charges.
var charges := -1


## The tooltip: the name and hotkey, the cost and time of a production item, then why it is disabled.
func get_tooltip() -> String:
	var lines := PackedStringArray()
	lines.append(label if hotkey == KEY_NONE else "%s (%s)" % [label, OS.get_keycode_string(hotkey)])
	if entry != null and source == Source.PRODUCTION:
		var cost := PackedStringArray()
		for type: String in entry.cost:
			cost.append("%d %s" % [entry.cost[type], type])
		if entry.population > 0:
			cost.append("%d population" % entry.population)
		if not cost.is_empty():
			lines.append(", ".join(cost))
		lines.append("%s s" % String.num(entry.time, 2).trim_suffix(".0"))
	if charges >= 0:
		lines.append("%d charges" % charges)
	if not reason.is_empty():
		lines.append(reason)
	return "\n".join(lines)


## The hotkey as text ("Q"), or "" without one.
func get_hotkey_text() -> String:
	return "" if hotkey == KEY_NONE else OS.get_keycode_string(hotkey)
