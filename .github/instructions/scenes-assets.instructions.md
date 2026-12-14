---
applyTo: '{**/*.tscn,**/*.tres,**/*.gdshader,**/*.import,**/*.uid}'
description: 'Rules for Godot scenes, resources, shaders, and generated metadata.'
---

# Godot scene and asset rules

- Prefer editing scenes and resources with Godot or its text format rather than hand-generating binary resources.
- Keep node ownership, unique names, and signal connections intentional when refactoring scenes; delete scenes that a replacement makes obsolete.
- Use existing resources and feature folders before creating parallel assets.
- Keep addon scenes reusable; demo scenes live in `demo/<feature>/` (2D and 3D) with shared pieces in `demo/common/`.
- Do not hand-edit `.uid` or `.import` files. Allow Godot to regenerate them and review resulting diffs.
- Keep `.import/` and `.godot/` out of source control. Do not add generated export bundles.
- For shaders and textures, document required versions or dependencies and preserve source asset licenses.
