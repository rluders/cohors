@tool
extends RefCounted
## The only list of public types the Cohors editor plugin registers (C-21, registration part; M0-07, #394).
##
## Every row is a type a game places in a scene (a node) or authors in the inspector (a Resource). The
## row's script declares the same global class name, an icon under addons/cohors/icons/ (`@icon` in
## GDScript, `[Icon]` in C#; style rules in icons/README.md) and a class description. The Create Node
## dialog and the inspector's "New ..." menu show it once, with that icon, while the plugin is enabled;
## Godot hides the classes of a disabled addon. tests/gdscript/test_plugin_types.gd checks the table.
## A task that adds a public node or Resource appends one row here, in its group, and draws its icon.
## Row keys:
##   name   (String)  global class name shown in Create Node and the "New ..." menu
##   base   (String)  built-in base class, e.g. "Node3D" or "Resource"
##   script (String)  res:// path of the type's script

const TYPES: Array[Dictionary] = [
	# Core
	{"name": "EntityRegistry", "base": "Node", "script": "res://addons/cohors/core/entity_registry.gd"},
	{"name": "ModuleRegistry", "base": "Node", "script": "res://addons/cohors/core/modules/module_registry.gd"},
	{"name": "RTSController", "base": "Node", "script": "res://addons/cohors/core/rts_controller.gd"},
	{"name": "BaseManager", "base": "Node", "script": "res://addons/cohors/core/base_manager.gd"},
	{"name": "BaseComponent", "base": "Node", "script": "res://addons/cohors/core/base_component.gd"},
	# Entities
	{"name": "BaseEntity", "base": "Node3D", "script": "res://addons/cohors/entities/base_entity.gd"},
	{"name": "UnitEntity", "base": "Node3D", "script": "res://addons/cohors/entities/unit_entity.gd"},
	{"name": "BuildingEntity", "base": "Node3D", "script": "res://addons/cohors/entities/building_entity.gd"},
	{"name": "ResourceEntity", "base": "Node3D", "script": "res://addons/cohors/entities/resource_entity.gd"},
	{"name": "UnitEntity2D", "base": "Node2D", "script": "res://addons/cohors/entities/unit_entity_2d.gd"},
	{"name": "BuildingEntity2D", "base": "Node2D", "script": "res://addons/cohors/entities/building_entity_2d.gd"},
	{"name": "ResourceEntity2D", "base": "Node2D", "script": "res://addons/cohors/entities/resource_entity_2d.gd"},
	# Camera
	{"name": "CameraController", "base": "Node3D", "script": "res://addons/cohors/features/camera/camera_controller.gd"},
	{"name": "CameraController2D", "base": "Camera2D", "script": "res://addons/cohors/features/camera/camera_controller_2d.gd"},
	# Selection and commands
	{"name": "SelectionManager", "base": "Node", "script": "res://addons/cohors/features/selection/selection_manager.gd"},
	{"name": "SelectableComponent", "base": "Node", "script": "res://addons/cohors/features/selection/selectable_component.gd"},
	{"name": "CommandManager", "base": "Node", "script": "res://addons/cohors/features/command/command_manager.gd"},
	{"name": "RouteMarkers2D", "base": "Node2D", "script": "res://addons/cohors/features/command/route_markers_2d.gd"},
	{"name": "RouteMarkers3D", "base": "Node3D", "script": "res://addons/cohors/features/command/route_markers_3d.gd"},
	# Movement and navigation
	{"name": "MovementSystem", "base": "Node", "script": "res://addons/cohors/features/movement/movement_system.gd"},
	{"name": "NavigationBackend", "base": "Node", "script": "res://addons/cohors/dotnet/Navigation/NavigationBackend.cs"},
	{"name": "GridNavigationBackend", "base": "Node", "script": "res://addons/cohors/dotnet/Navigation/GridNavigationBackend.cs"},
	{"name": "NavmeshBackend2D", "base": "Node", "script": "res://addons/cohors/dotnet/Navigation/NavmeshBackend2D.cs"},
	{"name": "NavmeshBackend3D", "base": "Node", "script": "res://addons/cohors/dotnet/Navigation/NavmeshBackend3D.cs"},
	{"name": "NavigationGridRuntime", "base": "Node", "script": "res://addons/cohors/dotnet/Navigation/NavigationGridRuntime.cs"},
	{"name": "NavigationGridBaker", "base": "Node", "script": "res://addons/cohors/features/navigation/editor/navigation_grid_baker.gd"},
	{"name": "EnvironmentGeometryRuntime", "base": "Node", "script": "res://addons/cohors/dotnet/Environment/EnvironmentGeometryRuntime.cs"},
	# Simulation
	{"name": "SimulationFacade", "base": "Node", "script": "res://addons/cohors/features/simulation/simulation_facade.gd"},
	# Combat
	{"name": "AttackComponent", "base": "Node", "script": "res://addons/cohors/features/combat/attack_component.gd"},
	{"name": "MeleeAttackComponent", "base": "Node", "script": "res://addons/cohors/features/combat/melee_attack_component.gd"},
	{"name": "ProjectileAttackComponent", "base": "Node", "script": "res://addons/cohors/features/combat/projectile_attack_component.gd"},
	{"name": "DamageableComponent", "base": "Node", "script": "res://addons/cohors/features/combat/damageable_component.gd"},
	{"name": "ShieldComponent", "base": "Node", "script": "res://addons/cohors/features/combat/shield_component.gd"},
	{"name": "DownedComponent", "base": "Node", "script": "res://addons/cohors/features/combat/downed_component.gd"},
	{"name": "CombatFx2D", "base": "Node2D", "script": "res://addons/cohors/features/combat/presentation/combat_fx_2d.gd"},
	{"name": "CombatFx3D", "base": "Node3D", "script": "res://addons/cohors/features/combat/presentation/combat_fx_3d.gd"},
	{"name": "BattlefieldMarks2D", "base": "Node2D", "script": "res://addons/cohors/features/combat/presentation/battlefield_marks_2d.gd"},
	{"name": "BattlefieldMarks3D", "base": "Node3D", "script": "res://addons/cohors/features/combat/presentation/battlefield_marks_3d.gd"},
	# Economy and production
	{"name": "CollectableComponent", "base": "Node", "script": "res://addons/cohors/features/resource/collectable_component.gd"},
	{"name": "ProductionComponent", "base": "Node", "script": "res://addons/cohors/features/construction/production_component.gd"},
	{"name": "ConstructionSidebar", "base": "PanelContainer", "script": "res://addons/cohors/features/construction/ui/construction_sidebar.gd"},
	# Presentation and vision
	{"name": "MultiMeshPresentation2D", "base": "MultiMeshInstance2D", "script": "res://addons/cohors/features/presentation/2d/multimesh_presentation_2d.gd"},
	{"name": "MultiMeshPresentation3D", "base": "MultiMeshInstance3D", "script": "res://addons/cohors/features/presentation/3d/multimesh_presentation_3d.gd"},
	{"name": "VisionManager", "base": "Node", "script": "res://addons/cohors/features/vision/vision_manager.gd"},
	{"name": "FogOfWarManager", "base": "MeshInstance3D", "script": "res://addons/cohors/features/vision/fog_of_war.gd"},
	{"name": "Minimap", "base": "TextureRect", "script": "res://addons/cohors/features/vision/minimap.gd"},
	# Debug overlays
	{"name": "NavigationGridOverlay2D", "base": "Node2D", "script": "res://addons/cohors/debug/navigation_grid_overlay_2d.gd"},
	{"name": "NavigationGridOverlay3D", "base": "Node3D", "script": "res://addons/cohors/debug/navigation_grid_overlay_3d.gd"},
	{"name": "VisionOverlay2D", "base": "Node2D", "script": "res://addons/cohors/debug/vision_overlay_2d.gd"},
	{"name": "VisionOverlay3D", "base": "Node3D", "script": "res://addons/cohors/debug/vision_overlay_3d.gd"},
	{"name": "DangerMapOverlay2D", "base": "Node2D", "script": "res://addons/cohors/debug/danger_map_overlay_2d.gd"},
	{"name": "DangerMapOverlay3D", "base": "Node3D", "script": "res://addons/cohors/debug/danger_map_overlay_3d.gd"},
	{"name": "VisionRayDebug3D", "base": "Node3D", "script": "res://addons/cohors/features/vision/vision_ray_debug_3d.gd"},
	{"name": "DevConsoleOverlay", "base": "CanvasLayer", "script": "res://addons/cohors/debug/dev_console_overlay.gd"},
	# HUD
	{"name": "HudContext", "base": "Control", "script": "res://addons/cohors/ui/hud_context.gd"},
	{"name": "ResourceBar", "base": "PanelContainer", "script": "res://addons/cohors/ui/resource_bar/resource_bar.gd"},
	{"name": "SelectionPanel", "base": "PanelContainer", "script": "res://addons/cohors/ui/selection_panel/selection_panel.gd"},
	{"name": "ControlGroupBar", "base": "PanelContainer", "script": "res://addons/cohors/ui/control_group_bar/control_group_bar.gd"},
	{"name": "ProductionQueue", "base": "PanelContainer", "script": "res://addons/cohors/ui/production_queue/production_queue.gd"},
	{"name": "CommandCard", "base": "PanelContainer", "script": "res://addons/cohors/ui/command_card/command_card.gd"},
	# Map authoring
	{"name": "PathScatter3D", "base": "Node3D", "script": "res://addons/cohors/features/authoring/path_scatter_3d.gd"},
	{"name": "AreaScatter3D", "base": "Node3D", "script": "res://addons/cohors/features/authoring/area_scatter_3d.gd"},
	{"name": "StartPosition2D", "base": "Marker2D", "script": "res://addons/cohors/features/authoring/start_position_2d.gd"},
	{"name": "StartPosition3D", "base": "Marker3D", "script": "res://addons/cohors/features/authoring/start_position_3d.gd"},
	{"name": "ResourceSpawn2D", "base": "Marker2D", "script": "res://addons/cohors/features/authoring/resource_spawn_2d.gd"},
	{"name": "ResourceSpawn3D", "base": "Marker3D", "script": "res://addons/cohors/features/authoring/resource_spawn_3d.gd"},
	# State machine
	{"name": "StateMachine", "base": "Node", "script": "res://addons/cohors/features/state_machine/state_machine.gd"},
	{"name": "State", "base": "Node", "script": "res://addons/cohors/features/state_machine/state.gd"},
	# Resources
	{"name": "EventChannel", "base": "Resource", "script": "res://addons/cohors/core/events/event_channel.gd"},
	{"name": "ModuleSpec", "base": "Resource", "script": "res://addons/cohors/core/modules/module_spec.gd"},
	{"name": "PickingProfile", "base": "Resource", "script": "res://addons/cohors/core/spatial/picking_profile.gd"},
	{"name": "Catalog", "base": "Resource", "script": "res://addons/cohors/features/catalog/catalog.gd"},
	{"name": "CatalogEntry", "base": "Resource", "script": "res://addons/cohors/features/catalog/catalog_entry.gd"},
	{"name": "CommandCardOrder", "base": "Resource", "script": "res://addons/cohors/ui/command_card/command_card_order.gd"},
	{"name": "FormationLayout", "base": "Resource", "script": "res://addons/cohors/features/formation/formation_layout.gd"},
	{"name": "MovementProfile", "base": "Resource", "script": "res://addons/cohors/features/movement/movement_profile.gd"},
	{"name": "NavigationProfile", "base": "Resource", "script": "res://addons/cohors/features/navigation/navigation_profile.gd"},
	{"name": "MovementDomain", "base": "Resource", "script": "res://addons/cohors/features/navigation/movement_domain.gd"},
	{"name": "DomainConnector", "base": "Resource", "script": "res://addons/cohors/features/navigation/domain_connector.gd"},
	{"name": "NavigationGridResource", "base": "Resource", "script": "res://addons/cohors/dotnet/Navigation/NavigationGridResource.cs"},
	{"name": "EnvironmentGeometryResource", "base": "Resource", "script": "res://addons/cohors/dotnet/Environment/EnvironmentGeometryResource.cs"},
	{"name": "ProjectileData", "base": "Resource", "script": "res://addons/cohors/features/combat/projectile_data.gd"},
	{"name": "DebrisProfile", "base": "Resource", "script": "res://addons/cohors/features/combat/presentation/debris_profile.gd"},
	{"name": "DamageTypeMatrixResource", "base": "Resource", "script": "res://addons/cohors/dotnet/Combat/DamageTypeMatrixResource.cs"},
	{"name": "BuildingDefinition", "base": "Resource", "script": "res://addons/cohors/dotnet/Construction/BuildingDefinition.cs"},
	{"name": "AbilityDefinition", "base": "Resource", "script": "res://addons/cohors/dotnet/Gameplay/AbilityDefinition.cs"},
	{"name": "StatusEffectData", "base": "Resource", "script": "res://addons/cohors/dotnet/Gameplay/StatusEffectData.cs"},
	{"name": "UpgradeData", "base": "Resource", "script": "res://addons/cohors/dotnet/Upgrades/UpgradeData.cs"},
	{"name": "AreaScatterLayer", "base": "Resource", "script": "res://addons/cohors/features/authoring/area_scatter_layer.gd"},
	{"name": "MapDefinition", "base": "Resource", "script": "res://addons/cohors/features/authoring/map_definition.gd"},
	{"name": "MapPlayerSlot", "base": "Resource", "script": "res://addons/cohors/features/authoring/map_player_slot.gd"},
	{"name": "MapResourceSpawn", "base": "Resource", "script": "res://addons/cohors/features/authoring/map_resource_spawn.gd"},
	{"name": "MatchSetup", "base": "Resource", "script": "res://addons/cohors/features/match/match_setup.gd"},
	{"name": "PlayerSlot", "base": "Resource", "script": "res://addons/cohors/features/match/player_slot.gd"},
]

## Global classes of the addon that are deliberately not listed: editor internals, nodes another listed
## node owns, and Resources built by code at runtime rather than authored. The test fails on any Node or
## Resource class that is in neither list, so a new public type cannot be forgotten.
const UNLISTED: PackedStringArray = [
	"DebugDock",  # the editor's debug dock (editor/), added by the plugin itself
	"DebugGraph",  # a chart inside the debug dock
	"FrameworkInteropProbe",  # the GDScript to C# interop smoke test (M0-02)
	"MovementBackend",  # created and owned by MovementSystem
	"SimulationDriver",  # created and owned by SimulationFacade
	"GameEvent",  # an event envelope built by the emitter
	"Command",  # an order built by CommandManager
	"AttackTarget",  # a target handle built by attackers
	"StateData",  # transition data built by a State
]
