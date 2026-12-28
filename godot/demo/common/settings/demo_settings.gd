class_name DemoSettings
extends RefCounted
## The demos' settings (#489), stored through CohorsSettings (#418) in `user://`: the video values and
## quality presets, the master volume and window mode CohorsSettings has, the key bindings, and the
## launcher's 2D | 3D | All choice. Every change applies at once and is saved at once.
##
## A quality preset (Low / Medium / High) sets the values in PRESETS; changing one of them by hand turns
## the preset to Custom. The 3D values apply to `viewport` (the root window in the demos), the shadow
## quality also to the RenderingServer, and SSAO to the environment `viewport` shows (`apply_to_scene()`
## after a scene change).

## Every save: OK, or the error that kept the file from being written (the change still applies).
signal save_finished(error: Error)

const VIDEO := CohorsSettings.SECTION_VIDEO
const AUDIO := CohorsSettings.SECTION_AUDIO
const DEMOS := "demos"
const QUALITY := "quality"
const WINDOW_MODE := CohorsSettings.WINDOW_MODE
const VSYNC := "vsync"
## Frames per second, 0 for no limit (Engine.max_fps).
const MAX_FPS := "max_fps"
## Viewport.scaling_3d_scale.
const RENDER_SCALE := "render_scale"
## A Viewport.MSAA value.
const MSAA_2D := "msaa_2d"
const MSAA_3D := "msaa_3d"
## 0 low, 1 medium, 2 high: the shadow atlas size and soft shadow filter.
const SHADOW_QUALITY := "shadow_quality"
const SSAO := "ssao"
const MASTER_VOLUME := CohorsSettings.MASTER_VOLUME
## The launcher's variant filter, a DemoCatalog.VARIANT_* value.
const LAUNCHER_VARIANT := "launcher_variant"

const QUALITY_LOW := "low"
const QUALITY_MEDIUM := "medium"
const QUALITY_HIGH := "high"
const QUALITY_CUSTOM := "custom"
const QUALITIES: Array[String] = [QUALITY_LOW, QUALITY_MEDIUM, QUALITY_HIGH, QUALITY_CUSTOM]
## The values each preset sets. Medium is the default and matches the engine defaults of the project.
const PRESETS := {
	QUALITY_LOW: {RENDER_SCALE: 0.75, MSAA_2D: Viewport.MSAA_DISABLED, MSAA_3D: Viewport.MSAA_DISABLED, SHADOW_QUALITY: 0, SSAO: false},
	QUALITY_MEDIUM: {RENDER_SCALE: 1.0, MSAA_2D: Viewport.MSAA_DISABLED, MSAA_3D: Viewport.MSAA_DISABLED, SHADOW_QUALITY: 1, SSAO: false},
	QUALITY_HIGH: {RENDER_SCALE: 1.0, MSAA_2D: Viewport.MSAA_2X, MSAA_3D: Viewport.MSAA_4X, SHADOW_QUALITY: 2, SSAO: true},
}
const MAX_FPS_CHOICES: Array[int] = [0, 30, 60, 120, 144, 240]
const SHADOW_ATLAS_SIZES: Array[int] = [2048, 4096, 8192]
const SHADOW_FILTERS: Array[int] = [RenderingServer.SHADOW_QUALITY_HARD, RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_HIGH]

## The store: its `get_rebindable_actions()`, `rebind()`, `conflicts()` and `reset()` serve the Controls tab.
var store: CohorsSettings
var _viewport: Viewport
var _applying_preset := false
## The result of the last save(): OK, or the error a settings screen shows.
var last_save_error := OK


func _init(viewport: Viewport, settings_path: String = CohorsSettings.DEFAULT_PATH) -> void:
	_viewport = viewport
	store = CohorsSettings.new(settings_path)
	store.register_setting(VIDEO, QUALITY, QUALITY_MEDIUM, _apply_quality, func(value: Variant) -> bool: return QUALITIES.has(value))
	var vsync := int(ProjectSettings.get_setting("display/window/vsync/vsync_mode", DisplayServer.VSYNC_ENABLED)) != DisplayServer.VSYNC_DISABLED
	store.register_setting(VIDEO, VSYNC, vsync, _apply_vsync)
	store.register_setting(VIDEO, MAX_FPS, 0, _apply_max_fps, func(value: Variant) -> bool: return value >= 0 and value <= 1000)
	var medium: Dictionary = PRESETS[QUALITY_MEDIUM]
	store.register_setting(VIDEO, RENDER_SCALE, medium[RENDER_SCALE], _apply_render_scale, func(value: Variant) -> bool: return value >= 0.25 and value <= 2.0)
	store.register_setting(VIDEO, MSAA_2D, medium[MSAA_2D], _apply_msaa_2d, _is_msaa)
	store.register_setting(VIDEO, MSAA_3D, medium[MSAA_3D], _apply_msaa_3d, _is_msaa)
	store.register_setting(VIDEO, SHADOW_QUALITY, medium[SHADOW_QUALITY], _apply_shadow_quality, func(value: Variant) -> bool: return value >= 0 and value < SHADOW_ATLAS_SIZES.size())
	store.register_setting(VIDEO, SSAO, medium[SSAO], _apply_ssao)
	store.register_setting(DEMOS, LAUNCHER_VARIANT, DemoCatalog.VARIANT_ALL, Callable(),
		func(value: Variant) -> bool: return [DemoCatalog.VARIANT_ALL, DemoCatalog.VARIANT_2D, DemoCatalog.VARIANT_3D].has(value))


## Reads the settings file and applies everything. See CohorsSettings.load_settings().
func load_settings() -> Error:
	return store.load_settings()


func get_value(section: String, key: String) -> Variant:
	return store.get_value(section, key)


## Sets, applies and saves a value. A value a preset sets, changed by hand, turns the preset to Custom.
## Returns whether the value was accepted; whether it was saved is in `last_save_error` and `save_finished`.
func set_value(section: String, key: String, value: Variant) -> bool:
	if not store.set_value(section, key, value):
		return false
	if section == VIDEO and _is_preset_key(key) and not _applying_preset:
		var quality: String = store.get_value(VIDEO, QUALITY)
		if quality != QUALITY_CUSTOM and PRESETS[quality][key] != store.get_value(VIDEO, key):
			store.set_value(VIDEO, QUALITY, QUALITY_CUSTOM)
	save()
	return true


## Binds `action` to `event` and saves. See CohorsSettings.rebind().
func rebind(action: StringName, event: InputEvent) -> bool:
	if not store.rebind(action, event):
		return false
	save()
	return true


## Puts every video and audio value and every key binding back to its default, and saves. The
## launcher's filter is kept.
func reset_to_defaults() -> void:
	store.reset_value(VIDEO, QUALITY)
	for key in [WINDOW_MODE, VSYNC, MAX_FPS, RENDER_SCALE, MSAA_2D, MSAA_3D, SHADOW_QUALITY, SSAO]:
		store.reset_value(VIDEO, key)
	store.reset_value(AUDIO, MASTER_VOLUME)
	store.reset_all_bindings()
	save()


## Writes the file and reports the outcome through `save_finished` and `last_save_error`.
func save() -> Error:
	last_save_error = store.save_settings()
	save_finished.emit(last_save_error)
	return last_save_error


## Applies what depends on the scene shown: SSAO on its environment.
func apply_to_scene() -> void:
	_apply_ssao(store.get_value(VIDEO, SSAO))


## The environments `viewport` renders with: its world's, which a WorldEnvironment sets.
func environments() -> Array[Environment]:
	var result: Array[Environment] = []
	if _viewport == null:
		return result
	var world := _viewport.find_world_3d()
	if world != null and world.environment != null:
		result.append(world.environment)
	return result


static func _is_preset_key(key: String) -> bool:
	return (PRESETS[QUALITY_MEDIUM] as Dictionary).has(key)


static func _is_msaa(value: Variant) -> bool:
	return value >= Viewport.MSAA_DISABLED and value < Viewport.MSAA_MAX


func _apply_quality(value: Variant) -> void:
	if not PRESETS.has(value) or _applying_preset:
		return
	_applying_preset = true
	var preset: Dictionary = PRESETS[value]
	for key: String in preset:
		store.set_value(VIDEO, key, preset[key])
	_applying_preset = false


func _apply_vsync(value: Variant) -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if value else DisplayServer.VSYNC_DISABLED)


func _apply_max_fps(value: Variant) -> void:
	Engine.max_fps = value


func _apply_render_scale(value: Variant) -> void:
	if _viewport != null:
		_viewport.scaling_3d_scale = value


func _apply_msaa_2d(value: Variant) -> void:
	if _viewport != null:
		_viewport.msaa_2d = value


func _apply_msaa_3d(value: Variant) -> void:
	if _viewport != null:
		_viewport.msaa_3d = value


func _apply_shadow_quality(value: Variant) -> void:
	var size: int = SHADOW_ATLAS_SIZES[value]
	RenderingServer.directional_shadow_atlas_set_size(size, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(SHADOW_FILTERS[value])
	RenderingServer.positional_soft_shadow_filter_set_quality(SHADOW_FILTERS[value])
	if _viewport != null:
		_viewport.positional_shadow_atlas_size = size


func _apply_ssao(value: Variant) -> void:
	for environment in environments():
		environment.ssao_enabled = value
