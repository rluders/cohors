@tool
@icon("res://addons/cohors/icons/catalog_entry.svg")
class_name CatalogEntry
extends Resource
## One thing a game can make or do (#405): a unit, a building, an upgrade, an ability or an order.
##
## The record the editor table, the tech tree, the command card and the match setup read, and the
## data ProductionComponent.request_entry() queues from. It holds what the item is called and looks
## like, what it makes (`scene`, or a `definition` Resource), what it costs, and what gates it. It is
## data only: a Catalog groups entries, validates them and registers their requirements.

## What an entry is.
enum Kind { UNIT, BUILDING, UPGRADE, ABILITY, ORDER }

## Unique id in its Catalog; other entries name it in `requires`.
@export var id: StringName
@export var display_name := ""
@export_multiline var description := ""
@export var icon: Texture2D
@export var kind: Kind = Kind.UNIT

@export_group("Makes")
## What a unit or building spawns. Required for those kinds (Catalog validation).
@export var scene: PackedScene
## The rules behind the entry: a BuildingDefinition (footprint, work) or an AbilityDefinition.
@export var definition: Resource

@export_group("Production")
## Resource type to amount, e.g. {"gold": 40}. ProductionComponent.request_entry() charges it.
@export var cost: Dictionary[String, int] = {}
## Seconds the item takes to produce.
@export_range(0.0, 3600.0, 0.01, "or_greater") var time := 5.0
## What the produced unit costs in its team's population.
@export_range(0, 100, 1, "or_greater") var population := 0

@export_group("Gating and input")
## Ids this entry needs: other entries of the Catalog (they must be unlocked) and custom requirement
## ids from Catalog.requirements.
@export var requires: Array[StringName] = []
## The key that issues it on a command card. KEY_NONE: no hotkey. Two entries a producer kind shares must
## not use the same key (Catalog validation).
@export var hotkey: Key = KEY_NONE
## Its cell on a command card (#415): (column, row) from the top left. (-1, -1): the card places it in the
## first free cell of its row. An ABILITY entry places the ability whose id it has.
@export var card_cell := Vector2i(-1, -1)
## The producer kinds (ProductionComponent.producer_kind) that may make it. Empty: no producer makes it.
@export var producer_kinds: Array[StringName] = []


## True when `producer_kind` is listed in producer_kinds.
func is_made_by(producer_kind: StringName) -> bool:
	return producer_kinds.has(producer_kind)


## The sum of every amount in `cost`: the single number ProductionComponent reports refunds from.
func total_cost() -> int:
	var total := 0
	for amount: int in cost.values():
		total += amount
	return total
