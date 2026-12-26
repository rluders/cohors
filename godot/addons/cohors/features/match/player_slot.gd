@tool
@icon("res://addons/cohors/icons/start_position.svg")
class_name PlayerSlot
extends Resource
## One player of a MatchSetup (#417): which team it plays, with whom, where it starts and with what.

## Who plays the slot. AI is reserved for later and fails validation.
enum Controller { LOCAL, NONE, AI }

## The team id: the owner of the slot's stock, units and doctrine. Unique in the setup.
@export_range(0, 63, 1, "or_greater") var team := 0
## Teams with the same alliance win together (MatchRulesBridge.add_team).
@export_range(0, 63, 1, "or_greater") var alliance := 0
## The team's color, for the HUD and minimap. The loader does not apply it.
@export var color := Color.WHITE
## A key of MatchSetup.factions: the doctrine granted to the team. Empty: no doctrine.
@export var faction: StringName
@export var controller: Controller = Controller.LOCAL
## The map start the slot starts at: a MatchSetup.map_definition slot index, or else the `slot` of a
## StartPosition2D/3D marker in the map scene.
@export_range(0, 63, 1, "or_greater") var start_index := 0
## Resource type to amount, deposited into the team's stock, e.g. {"gold": 200}.
@export var starting_resources: Dictionary[String, int] = {}
## Units (or buildings) spawned at the start, in order. Each needs a scene.
@export var starting_units: Array[CatalogEntry] = []
