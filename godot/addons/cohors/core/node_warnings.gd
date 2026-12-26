@tool
class_name NodeWarnings
extends RefCounted
## Shared pieces of the Cohors nodes' configuration warnings (#398). Every public node keeps its own rules
## in `_get_configuration_warnings` (the triangle in the scene tree) and its quick fixes in
## `get_configuration_fixes`; these helpers give the rules one wording. Runtime code, not editor code:
## exports drop addons/cohors/editor, and the node scripts ship. A Resource's problems come from the
## Resource's own `get_warnings()`, the same messages CohorsValidation shows in the inspector.
##
## A quick fix is a Dictionary the editor applies with undo (editor/node_quick_fix.gd):
##   {label, property, value}                 sets `property` of the node to `value`
##   {label, add_component, name, entity}     adds a `name` node with script `add_component` under the
##                                            entity's Components node (made when missing)


## The warning of a component that has no entity, or "". The entity is the component's owner (the root
## of the scene it is saved in), which most components read; `reads_owner` false takes the node whose
## Components node holds it instead, for components that only need BaseComponent.find_on to find them.
static func component_entity_problem(component: Node, reads_owner := true) -> String:
	var parent := component.get_parent()
	var entity := component.owner if reads_owner else (parent.get_parent() if parent != null else null)
	if not BaseComponent.is_entity(entity):
		if reads_owner:
			return "%s's owner is not an entity: put it under the Components node of a BaseEntity (or of a node with `entity_id` and `team`), saved in that entity's scene." % component.name
		return "%s is not under the Components node of an entity: move it under the Components node of a BaseEntity (or of a node with `entity_id` and `team`)." % component.name
	if parent == null or parent != entity.get_node_or_null(^"Components"):
		return "%s is not under its entity's Components node, so get_component() and the other components cannot find it: move it there." % component.name
	return ""


## The warning when `entity` has no component of `type` (a class such as DamageableComponent), or "".
## `why` says what breaks without it.
static func missing_component(entity: Node, type: Script, why: String) -> String:
	if not BaseComponent.is_entity(entity) or BaseComponent.find_on(entity, type) != null:
		return ""
	var type_name := type.get_global_name()
	return "The entity has no %s: %s. Add a %s under its Components node." % [type_name, why, type_name]


## The quick fix that adds the missing `type` component to `entity`, or {} when it cannot be offered:
## the entity must be the root of the edited scene, so the new node is saved with it.
static func add_component_fix(entity: Node, type: Script) -> Dictionary:
	if not BaseComponent.is_entity(entity) or entity.owner != null or BaseComponent.find_on(entity, type) != null:
		return {}
	var type_name := type.get_global_name()
	return {"label": "Add the missing %s" % type_name, "add_component": type, "name": type_name, "entity": entity}


## The warning of an entity or controller whose `team` cannot be an owner, or "". `allow_neutral` is
## false for nodes that act for a team (units, controllers): Ownership.NEUTRAL is then "no team".
static func team_problem(team: int, allow_neutral: bool) -> String:
	if team == Ownership.NEUTRAL and not allow_neutral:
		return "team is NEUTRAL (-1): no team can select or command it. Set team to 0 or more."
	if not Ownership.is_valid_owner(team):
		return "team %d is not a valid owner: set it to 0..%d, or -1 (NEUTRAL)." % [team, Ownership.MAX_TEAM]
	return ""


## The warnings every entity node shares (BaseEntity, UnitEntity2D, BuildingEntity2D, ...): its team.
## `allow_neutral` is false for units, which act for a team.
static func entity_problems(entity: Node, allow_neutral: bool) -> PackedStringArray:
	var warnings := PackedStringArray()
	add(warnings, team_problem(entity.get("team"), allow_neutral))
	return warnings


## The warnings of a unit (UnitEntity, UnitEntity2D) in a `dimension` (2 or 3) world: its team and its
## movement and navigation profiles.
static func unit_problems(unit: Node, dimension: int) -> PackedStringArray:
	var warnings := entity_problems(unit, false)
	warnings.append_array(resource_problems("movement_profile", unit.get("movement_profile")))
	var navigation := unit.get("navigation_profile") as NavigationProfile
	warnings.append_array(resource_problems("navigation_profile", navigation))
	if navigation != null and navigation.dimension != dimension:
		warnings.append("navigation_profile is a %dD profile on a %dD unit: its paths are refused. Assign a profile whose dimension is %d." % [navigation.dimension, dimension, dimension])
	return warnings


## `profile.get_warnings()` (NavigationProfile, MovementProfile, ...) prefixed with the property that
## holds it; empty for a null profile.
static func resource_problems(property: String, profile: Resource) -> PackedStringArray:
	var warnings := PackedStringArray()
	if profile != null and profile.has_method("get_warnings"):
		for message: String in profile.get_warnings():
			warnings.append("%s: %s. Fix the resource." % [property, message])
	return warnings


## The warning for an empty event channel `property` the node needs for `domain` events, or "".
static func missing_channel(channel: EventChannel, property: String, domain: StringName, why: String) -> String:
	if channel != null:
		return ""
	return "%s is empty: %s. Assign the %s EventChannel the rest of the scene uses." % [property, why, domain]


## The warning when a channel carries another domain than `domain`, or "". A channel without a domain
## is accepted (the domain is informational).
static func channel_domain_problem(channel: EventChannel, property: String, domain: StringName) -> String:
	if channel == null or channel.domain.is_empty() or channel.domain == domain:
		return ""
	return "%s carries '%s' events, not '%s': assign the %s channel." % [property, channel.domain, domain, domain]


## The quick fix that assigns the channel of `domain` another node of `node`'s scene already uses, or
## {} when there is none (or `property` is already set).
static func assign_channel_fix(node: Node, property: StringName, domain: StringName) -> Dictionary:
	if node.get(property) != null:
		return {}
	var channel := find_channel(node, domain)
	if channel == null:
		return {}
	var label := channel.resource_path.get_file() if not channel.resource_path.is_empty() else String(domain)
	return {"label": "Assign the scene's %s event channel (%s)" % [domain, label], "property": property, "value": channel}


## The first EventChannel of `domain` held by an exported property of a node in `node`'s scene, in
## tree order, or null.
static func find_channel(node: Node, domain: StringName) -> EventChannel:
	var root := scene_root(node)
	for other: Node in [root] + root.find_children("*", "", true, false):
		if other == node:
			continue
		for property: Dictionary in other.get_property_list():
			if property["usage"] & PROPERTY_USAGE_STORAGE == 0 or property["type"] != TYPE_OBJECT:
				continue
			var channel := other.get(property["name"]) as EventChannel
			if channel != null and channel.domain == domain:
				return channel
	return null


## The root of the scene `node` is saved in (its owner), or the top of its tree when it has none.
static func scene_root(node: Node) -> Node:
	if node.owner != null:
		return node.owner
	var top: Node = node
	while top.get_parent() != null and not top.get_parent() is Window:
		top = top.get_parent()
	return top


## True in the editor, after turning off `node`'s processing and input: the Cohors nodes are tool scripts
## for their warnings only, so their _ready returns when this is true and nothing runs in the editor.
static func idle_in_editor(node: Node) -> bool:
	if not Engine.is_editor_hint():
		return false
	node.set_process(false)
	node.set_physics_process(false)
	node.set_process_input(false)
	node.set_process_unhandled_input(false)
	return true


## Appends `message` to `warnings` unless it is empty.
static func add(warnings: PackedStringArray, message: String) -> void:
	if not message.is_empty():
		warnings.append(message)


## Appends `fix` to `fixes` unless it is empty.
static func add_fix(fixes: Array[Dictionary], fix: Dictionary) -> void:
	if not fix.is_empty():
		fixes.append(fix)
