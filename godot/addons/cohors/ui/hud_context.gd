@icon("res://addons/cohors/icons/hud_context.svg")
class_name HudContext
extends Control
## The root of a HUD (#401, #412): it holds the modules the HUD widgets read, so each widget finds them
## in one place instead of reaching into the scene. Set the node modules and channels with the exports, or
## everything, the C# modules included, with one bind() call.
##
## The structure every HUD widget follows:
## - A widget is a Control scene plus a RefCounted model. The model turns the modules' signals and the
##   channels' events into display state and is tested without rendering; the scene only draws it.
## - A widget finds its context through its exported `context_path`, or failing that the nearest ancestor
##   HudContext (find_for()). It reads modules from here and updates from signals and events only: it
##   never polls scene nodes or reads them every frame. When bind() changes the context, `bound` tells
##   every widget to rebind. A widget binds in _ready when the context already has what it reads, else
##   once at the end of that frame (call_deferred), so a game that calls bind() in its own _ready, which
##   runs after its children's, gets no warning.
## - A widget that lacks a module it needs calls require(): it warns once, naming the widget and the
##   module, and draws what it can instead of failing.
## - The look is the theme's. This node is a full-rect Control that ignores the mouse, and its `theme`
##   (the neutral DEFAULT_THEME unless you set another) styles every widget below it. Widgets set no theme
##   of their own, so swapping this one changes the look and nothing else. A widget sets `mouse_filter = MOUSE_FILTER_STOP` where it
##   takes clicks, and world input (SelectionManager, CommandManager) ignores clicks over the GUI (#383).

## Emitted after bind() changed any module; widgets rebind from it.
signal bound

## What bind() accepts, each the name of a property here.
const MODULES: Array[StringName] = [
	&"selection", &"commands", &"economy", &"population", &"abilities", &"requirements",
	&"selection_channel", &"orders_channel", &"combat_channel", &"economy_channel", &"production_channel",
	&"entity_channel", &"local_team", &"team_of", &"catalog", &"kind_of", &"describe_entity", &"requirement_context",
]
## The neutral theme a context starts with.
const DEFAULT_THEME := "res://addons/cohors/ui/theme/hud_theme.tres"

@export var selection: SelectionManager
@export var commands: CommandManager
## The team whose stock, population and selection the HUD shows.
@export var local_team := 0
## What the game makes (#405): widgets take names and icons from its entries (the selection panel, #413).
@export var catalog: Catalog
@export_group("Event channels")
@export var selection_channel: EventChannel
@export var orders_channel: EventChannel
@export var combat_channel: EventChannel
@export var economy_channel: EventChannel
@export var production_channel: EventChannel
## The lifecycle channel (EntityRegistry.events): ENTITY_DESPAWNED tells widgets an entity left.
@export var entity_channel: EventChannel
@export_group("")

## The C# modules cannot be exported (they are RefCounted, not Resources): set them with bind().
var economy: EconomyModule
var population: PopulationModule
var abilities: AbilityRuntimeBridge
## Checks a catalog entry's `requires` (Catalog.register_requirements) for the command card (#415).
var requirements: RequirementModule
## Optional `func(entity_id: int) -> int`: the team of an entity. Widgets use it to keep only the local
## team's events from a shared channel (a producer's PRODUCTION_BLOCKED); without it every event counts.
var team_of: Callable
## Optional `func(entity_id: int) -> StringName`: the kind of an entity, a `catalog` entry id when it has one
## (#413). Without it, or when it returns "", a widget takes the catalog entry whose scene made the entity.
var kind_of: Callable
## Optional `func(entity_id: int) -> Dictionary`: what an entity is, for the command card (#415). Keys, all
## optional: "kind" (StringName: the entities of a mixed selection are grouped by it), "orders" (Array of
## order ids it takes: Command.MOVE, STOP, HOLD, ATTACK_MOVE) and "producer" (its ProductionComponent).
## Without it, or for an empty Dictionary, an entity is of kind &"" and takes no order.
var describe_entity: Callable
## Optional `func(team: int) -> Dictionary`: the RequirementModule context of a team ("unlocked", "values",
## "flags"), which `requirements` checks entries against. Without it the context is empty.
var requirement_context: Callable
## Every warning this context gave, in order (tests read it; each also went to push_warning).
var warnings: PackedStringArray = []

var _warned := {} # "widget/module" -> true, so a missing module warns once per widget


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme = load(DEFAULT_THEME)


## Sets several modules at once from `modules` (keys from MODULES, e.g. {"economy": economy, "population":
## population, "local_team": 0}), then emits `bound` once. A null value clears that module. An unknown key
## or a value of the wrong type is skipped with a warning; returns false when anything was skipped.
func bind(modules: Dictionary) -> bool:
	var ok := true
	for key: Variant in modules:
		var name := StringName(str(key))
		if not MODULES.has(name):
			_warn("HudContext.bind: unknown module \"%s\" (known: %s)." % [name, ", ".join(MODULES)])
			ok = false
			continue
		var value: Variant = modules[key]
		if value == null and name in [&"team_of", &"kind_of", &"describe_entity", &"requirement_context"]:
			value = Callable()  # null clears a callable module too
		if not _accepts(name, value):
			_warn("HudContext.bind: \"%s\" cannot be a %s." % [name, type_string(typeof(value)) if not value is Object else (value as Object).get_class()])
			ok = false
			continue
		set(name, value)
	bound.emit()
	return ok


## True when `module` (a name from MODULES) is set.
func has_module(module: StringName) -> bool:
	var value: Variant = get(module)
	if value is Callable:
		return (value as Callable).is_valid()
	return value != null


## True when every module of `modules` is set. Each missing one warns once for `widget`: "<widget>: the
## HudContext has no <module>; set it on the context or with bind({"<module>": ...})". Never fails harder.
func require(widget: String, modules: Array[StringName]) -> bool:
	var ok := true
	for module in modules:
		if has_module(module):
			continue
		ok = false
		var key := "%s/%s" % [widget, module]
		if _warned.has(key):
			continue
		_warned[key] = true
		_warn("%s: the HudContext has no %s; set it on the context or with bind({\"%s\": ...})." % [widget, module, module])
	return ok


## The kind of entity `id` (#414): `kind_of(id)` when it is set and returns a kind, else the id of the
## `catalog` entry whose `scene` made `node` (the entity's Node; null for a simulated unit), else the name of
## that scene file, else `fallback`.
func kind_for(id: int, node: Node, fallback: StringName = &"unit") -> StringName:
	if kind_of.is_valid():
		var kind := StringName(str(kind_of.call(id)))
		if not kind.is_empty():
			return kind
	if node == null or node.scene_file_path.is_empty():
		return fallback
	if catalog != null:
		for entry in catalog.entries:
			if entry != null and entry.scene != null and entry.scene.resource_path == node.scene_file_path:
				return entry.id
	return StringName(node.scene_file_path.get_file().get_basename())


## The `catalog` entry of `kind`, or null (no catalog, or no such entry).
func entry_for(kind: StringName) -> CatalogEntry:
	return catalog.get_entry(kind) if catalog != null else null


## The name a widget shows for `kind`: its catalog entry's display_name, else the kind, capitalized.
func kind_name(kind: StringName) -> String:
	var entry := entry_for(kind)
	if entry != null and not entry.display_name.is_empty():
		return entry.display_name
	return String(kind).capitalize()


## The context of `widget`: the HudContext at `path` (relative to the widget) when it is set, else the
## nearest ancestor HudContext. Null, with a warning naming the widget, when there is none.
static func find_for(widget: Node, path: NodePath = NodePath()) -> HudContext:
	if not path.is_empty():
		var node := widget.get_node_or_null(path)
		if node is HudContext:
			return node
		push_warning("%s: context_path %s is not a HudContext." % [widget.name, path])
		return null
	var parent := widget.get_parent()
	while parent != null:
		if parent is HudContext:
			return parent
		parent = parent.get_parent()
	push_warning("%s: no HudContext above it and no context_path; it shows nothing." % widget.name)
	return null


func _accepts(name: StringName, value: Variant) -> bool:
	if name == &"local_team":
		return value is int
	if name in [&"team_of", &"kind_of", &"describe_entity", &"requirement_context"]:
		return value is Callable
	if value == null:
		return true
	match name:
		&"selection":
			return value is SelectionManager
		&"commands":
			return value is CommandManager
		&"economy":
			return value is EconomyModule
		&"population":
			return value is PopulationModule
		&"abilities":
			return value is AbilityRuntimeBridge
		&"catalog":
			return value is Catalog
		&"requirements":
			return value is RequirementModule
	return value is EventChannel


func _warn(message: String) -> void:
	warnings.append(message)
	push_warning(message)
