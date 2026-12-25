@tool
@icon("res://addons/cohors/icons/module_registry.svg")
class_name ModuleRegistry
extends Node
## ModuleRegistry (C-05, M1-05): registers ModuleSpecs and reports duplicates, missing dependencies,
## dependency cycles, and invalid backends. Declarative: it is not a service locator and never
## creates modules or backends. Order comes from the dependency graph, never registration order.
##
## Events (E-10) go to `events` when set: MODULE_REGISTERED on each registration and MODULE_WARNING
## for each problem validate() finds. The same news is also available as signals.

signal module_registered(spec: ModuleSpec)
signal module_warning(module_id: StringName, other_id: StringName, message: String)

enum Severity { WARNING, ERROR }

## Specs registered when the node enters the tree (and checked in the editor).
@export var specs: Array[ModuleSpec] = []:
	set(value):
		specs = value
		update_configuration_warnings()
## Optional channel for E-10 framework events.
@export var events: EventChannel

var _specs := {}
## Messages for specs register() rejected.
var _rejections: Array[String] = []
var _quiet := false


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	for spec in specs:
		register(spec)
	for problem in validate():
		push_warning("ModuleRegistry: %s" % problem["message"])


## Registers `spec`. Rejects (and reports) null specs, empty IDs, and duplicate IDs.
func register(spec: ModuleSpec) -> bool:
	if spec == null or spec.id.is_empty():
		_warn(&"", &"", "a module spec without an id was rejected")
		return false
	if _specs.has(spec.id):
		_warn(spec.id, spec.id, "duplicate module id '%s' was rejected" % spec.id)
		return false
	_specs[spec.id] = spec
	module_registered.emit(spec)
	_emit(GameEvents.MODULE_REGISTERED, {"module": String(spec.id)})
	return true


func get_spec(module_id: StringName) -> ModuleSpec:
	return _specs.get(module_id)


## Every registered ID, sorted.
func module_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	ids.assign(_specs.keys())
	ids.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a) < String(b))
	return ids


func set_enabled(module_id: StringName, value: bool) -> bool:
	var spec: ModuleSpec = _specs.get(module_id)
	if spec == null:
		return false
	spec.enabled = value
	return true


## Enabled modules whose dependencies are all active, in dependency order (dependencies first; ties
## by ID). Modules in a cycle or with a missing dependency are never active.
func active_ids() -> Array[StringName]:
	var active := {}
	var changed := true
	while changed:
		changed = false
		for module_id in module_ids():
			var spec: ModuleSpec = _specs[module_id]
			if active.has(module_id) or not spec.enabled:
				continue
			if spec.dependencies.all(func(dep: StringName) -> bool: return active.has(dep)):
				active[module_id] = true
				changed = true
	return _ordered(active.keys())


## Every problem with the registered specs, each a Dictionary {severity, module, other, message}.
## Each problem is also sent as MODULE_WARNING. A cycle is reported once, naming its modules.
func validate() -> Array[Dictionary]:
	var problems: Array[Dictionary] = []
	for module_id in module_ids():
		var spec: ModuleSpec = _specs[module_id]
		for dep in spec.dependencies:
			if not _specs.has(dep):
				problems.append(_problem(Severity.ERROR, module_id, dep, "module '%s' depends on missing module '%s'" % [module_id, dep]))
			elif spec.enabled and not (_specs[dep] as ModuleSpec).enabled:
				problems.append(_problem(Severity.WARNING, module_id, dep, "module '%s' is enabled but depends on disabled module '%s'" % [module_id, dep]))
		if not spec.backends.is_empty() and not spec.backend.is_empty() and not spec.backend in spec.backends:
			problems.append(_problem(Severity.ERROR, module_id, spec.backend, "module '%s' selects unknown backend '%s'" % [module_id, spec.backend]))
	for cycle in _cycles():
		var path := " -> ".join(cycle.map(func(m: StringName) -> String: return String(m)))
		problems.append(_problem(Severity.ERROR, cycle[0], cycle[1], "dependency cycle: %s" % path))
	for problem in problems:
		module_warning.emit(problem["module"], problem["other"], problem["message"])
		_emit(GameEvents.MODULE_WARNING, {"module": String(problem["module"]), "other": String(problem["other"]), "message": problem["message"]})
	return problems


static func has_errors(problems: Array[Dictionary]) -> bool:
	return problems.any(func(problem: Dictionary) -> bool: return problem["severity"] == Severity.ERROR)


func _get_configuration_warnings() -> PackedStringArray:
	var probe := ModuleRegistry.new()
	probe._quiet = true
	for spec in specs:
		probe.register(spec)
	var warnings := PackedStringArray()
	for problem in probe.validate():
		warnings.append(problem["message"])
	warnings.append_array(probe._rejections)
	probe.free()
	return warnings


## Each cycle once, as [a, b, ..., a], rotated to start at its smallest ID.
func _cycles() -> Array[Array]:
	var cycles: Array[Array] = []
	var seen := {}
	var state := {}
	for module_id in module_ids():
		_visit(module_id, [], state, cycles, seen)
	return cycles


func _visit(module_id: StringName, stack: Array, state: Dictionary, cycles: Array[Array], seen: Dictionary) -> void:
	if state.get(module_id) == 2 or not _specs.has(module_id):
		return
	if state.get(module_id) == 1:
		var cycle: Array = stack.slice(stack.find(module_id))
		var start := 0
		for i in cycle.size():
			if String(cycle[i]) < String(cycle[start]):
				start = i
		cycle = cycle.slice(start) + cycle.slice(0, start)
		var key := "|".join(cycle.map(func(m: StringName) -> String: return String(m)))
		if not seen.has(key):
			seen[key] = true
			cycles.append(cycle + [cycle[0]])
		return
	state[module_id] = 1
	stack.append(module_id)
	for dep in (_specs[module_id] as ModuleSpec).dependencies:
		_visit(dep, stack, state, cycles, seen)
	stack.pop_back()
	state[module_id] = 2


func _ordered(ids: Array) -> Array[StringName]:
	var ordered: Array[StringName] = []
	var placed := {}
	var remaining: Array[StringName] = []
	remaining.assign(ids)
	remaining.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a) < String(b))
	while not remaining.is_empty():
		for module_id in remaining:
			var deps: Array[StringName] = (_specs[module_id] as ModuleSpec).dependencies
			if deps.all(func(dep: StringName) -> bool: return placed.has(dep)):
				ordered.append(module_id)
				placed[module_id] = true
				remaining.erase(module_id)
				break
	return ordered


func _problem(severity: Severity, module_id: StringName, other_id: StringName, message: String) -> Dictionary:
	return {"severity": severity, "module": module_id, "other": other_id, "message": message}


func _warn(module_id: StringName, other_id: StringName, message: String) -> void:
	_rejections.append(message)
	if not _quiet:
		push_warning("ModuleRegistry: %s" % message)
	module_warning.emit(module_id, other_id, message)
	_emit(GameEvents.MODULE_WARNING, {"module": String(module_id), "other": String(other_id), "message": message})


func _emit(event_name: StringName, payload: Dictionary) -> void:
	if events != null:
		events.emit(GameEvent.create(event_name, EntityId.INVALID, EntityId.INVALID, null, payload))
