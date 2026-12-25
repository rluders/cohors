@icon("res://addons/cohors/icons/picking_profile.svg")
class_name PickingProfile
extends Resource
## Collision masks used by input picking (M0-10). Callers read masks from a profile instead of
## hardcoding them. Defaults keep the prototype's behaviour until selection and commands are replaced
## (M1-08, M1-09).

## Mask for click-selecting units.
@export_flags_3d_physics var select_mask := 3
## Mask for the hover target that commands act on.
@export_flags_3d_physics var command_mask := 255
