@icon("res://addons/cohors/icons/debris_profile.svg")
class_name DebrisProfile
extends Resource
## What a destroyed entity leaves on the battlefield (BattlefieldMarks2D / BattlefieldMarks3D): a burst of
## small pieces that fly out, land on the ground and fade, and one ground mark (scorch, crater, stain) that
## fades much later. Presentation only. An entity without a profile leaves nothing.
##
## The presenters find the profile of an entity through `BattlefieldMarksCore.profile_of`, by default its
## `debris_profile` property. One profile is shared by every entity of a kind; nothing in it changes at run
## time.

@export_group("Debris")
## Meshes of the pieces in 3D, used in turn (piece i takes meshes[i % size]). Empty: a unit box.
@export var meshes: Array[Mesh] = []
## Textures of the pieces in 2D, used in turn. Empty: a small white square.
@export var textures: Array[Texture2D] = []
## Material of every 3D piece. Null: the presenter's default, a dark grey.
@export var material: Material
## Tint of the 2D pieces.
@export var color := Color(0.35, 0.32, 0.3)
## Pieces per burst, clamped to the presenter's `max_pieces`. 0: no debris.
@export_range(0, 64, 1) var count := 8
## Largest piece size in world units; each piece is 60% to 100% of it.
@export_range(0.01, 10.0, 0.01, "or_greater") var size := 0.3
## Radius in world units of the area the pieces start from, around the entity's position (a building's
## footprint). 0: they all start at its position.
@export_range(0.0, 50.0, 0.01, "or_greater") var spread := 0.0
## Pieces start up to this many world units above the entity's position (the upper part of a building).
@export_range(0.0, 50.0, 0.01, "or_greater") var start_height := 0.0
## Largest launch speed in world units per second; each piece is 50% to 100% of it.
@export_range(0.0, 50.0, 0.1, "or_greater") var speed := 5.0
## Seconds from the burst until the pieces start to fade (they fly, land and lie still meanwhile).
@export_range(0.0, 120.0, 0.1, "or_greater") var debris_seconds := 4.0
## Seconds the pieces take to fade out.
@export_range(0.0, 30.0, 0.1, "or_greater") var debris_fade_seconds := 1.5

@export_group("Ground mark")
## Texture of the mark. Null: CombatFxCore.soft_disc(), tinted by `mark_color`.
@export var mark_texture: Texture2D
## Tint of the mark; its alpha is the mark's full opacity.
@export var mark_color := Color(0.08, 0.06, 0.05, 0.8)
## Diameter of the mark in world units; each mark is 85% to 115% of it. 0: no mark.
@export_range(0.0, 50.0, 0.01, "or_greater") var mark_size := 2.0
## Seconds the mark stays at full opacity.
@export_range(0.0, 3600.0, 0.1, "or_greater") var mark_seconds := 30.0
## Seconds the mark takes to fade out.
@export_range(0.0, 600.0, 0.1, "or_greater") var mark_fade_seconds := 8.0
