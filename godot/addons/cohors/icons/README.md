# Cohors editor icons

The icons the Create Node dialog and the inspector's "New ..." menu show for the public Cohors nodes and
Resources. Each row of [`plugin_types.gd`](../plugin_types.gd) names a script that points at one of these files
with `@icon("res://addons/cohors/icons/<name>.svg")` (GDScript) or `[Icon("...")]` (C#). A 2D and 3D pair
of the same node, or a runtime node and its authored Resource, may share an icon.

## Style

- 16 × 16 SVG: `width="16" height="16" viewBox="0 0 16 16"`, one glyph on a transparent background.
- One colour, `#b87a14`, for fills and strokes; no opacity, no other colours. It keeps a contrast of at
  least 3:1 on the light theme (`#f2f2f2`) and the default dark theme (`#363d4a`), and marks a row as a
  Cohors type at a glance.
- Strokes are 1.5 px with round caps and joins; cut-outs use `fill-rule="evenodd"`.
- The `.svg.import` files keep `editor/scale_with_editor_scale=true`, so the icons stay sharp at an
  editor scale above 100 %.

`tests/gdscript/test_plugin_types.gd` checks the size and the contrast, that every icon here is used,
and that every listed script declares an icon from this folder.

## Licence

The icons were drawn for Cohors and are distributed under the addon's licence, [`LICENSE`](../LICENSE)
(MIT).
