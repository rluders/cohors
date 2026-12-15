# Component access (C-22)

Components are child nodes of an entity's `Components` node, and they extend `BaseComponent`.
Framework and user code resolve them **by type**, never by node name:

```gdscript
var selectable := unit.get_component(SelectableComponent) as SelectableComponent
if selectable != null:
    selectable.select()

if unit.has_component(AttackComponent):  # MeleeAttackComponent and ProjectileAttackComponent match
    ...
```

- `get_component(type: Script)` returns the first child of `Components` that is an instance of
  `type` or of a subclass, in scene order. It returns `null`, with no error, when nothing matches,
  when the entity has no `Components` node, or when `type` is `null`.
- `has_component(type)` is `get_component(type) != null`.
- Renaming a component node changes nothing. Strings are not accepted; pass the class
  (`class_name`) or any `Script`.
- When several components match, the first in scene order wins. There is no priority and no cache.

Tests: `tests/gdscript/test_typed_components.gd`. It also checks that no `get_component("...")` or
`has_component("...")` remains in the addon or the demos.
