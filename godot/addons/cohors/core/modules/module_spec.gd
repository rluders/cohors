@icon("res://addons/cohors/icons/module_spec.svg")
class_name ModuleSpec
extends Resource
## ModuleSpec (C-05, M1-05): what a module consumes, produces, requires, and which backend it uses.
## Declarative only: the registry validates specs, it never instantiates modules or backends.

## Stable identifier, e.g. &"selection". Unique within a registry.
@export var id: StringName
@export var display_name: String
@export_multiline var description: String
## Events and commands the module consumes (GameEvents names or custom names).
@export var inputs: Array[StringName] = []
## Events the module emits.
@export var outputs: Array[StringName] = []
## IDs of the modules it requires.
@export var dependencies: Array[StringName] = []
## Named backends it can run on; empty when it has a single implementation.
@export var backends: Array[StringName] = []
## The selected backend; must be one of `backends` when that list is not empty.
@export var backend: StringName
@export var enabled := true
## Optional module-specific settings.
@export var config: Resource


static func create(module_id: StringName, deps: Array[StringName] = [], module_inputs: Array[StringName] = [],
		module_outputs: Array[StringName] = []) -> ModuleSpec:
	var spec := ModuleSpec.new()
	spec.id = module_id
	spec.display_name = String(module_id).capitalize()
	spec.dependencies = deps
	spec.inputs = module_inputs
	spec.outputs = module_outputs
	return spec
