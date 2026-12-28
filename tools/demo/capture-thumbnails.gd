extends SceneTree
## Demo thumbnails (#489), run by capture-thumbnails.sh, locally and not on CI: it needs rendering.
## Capture pass: opens each demo's 3D scene (else its 2D one; --variant 2 prefers 2D), waits --seconds
## (default 3), and saves the window, scaled to 480 x 270, as demo/<feature>/thumbnail.png.
## Link pass (--link, headless, after an import): sets each entry's `thumbnail` to its thumbnail.png.
## Usage: godot --path godot [-s|--headless -s] capture-thumbnails.gd -- [--link] [--seconds N] [--variant 2|3] [feature ...]

const SIZE := Vector2i(480, 270)
const FILE := "thumbnail.png"

var _seconds := 3.0
var _variant := 3
var _link := false
var _features: PackedStringArray = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		match args[i]:
			"--link":
				_link = true
			"--seconds", "--variant":
				if i + 1 >= args.size():
					printerr("capture-thumbnails: %s needs a value, e.g. --seconds 3 or --variant 2" % args[i])
					quit(2)
					return
				i += 1
				if args[i - 1] == "--seconds":
					_seconds = float(args[i])
				else:
					_variant = int(args[i])
			_:
				_features.append(args[i])
		i += 1
	if _link:
		quit(_link_thumbnails())
	elif DisplayServer.get_name() == "headless":
		printerr("capture-thumbnails: the capture pass needs rendering; run it without --headless")
		quit(2)
	else:
		_capture_all()


func _entries() -> Array[DemoEntry]:
	var result: Array[DemoEntry] = []
	for entry in DemoCatalog.discover():
		if _features.is_empty() or _features.has(_folder(entry).get_file()):
			result.append(entry)
	return result


func _capture_all() -> void:
	var failures := 0
	for entry in _entries():
		var other := 5 - _variant
		var scene := entry.scene_for(_variant) if entry.has_variant(_variant) else entry.scene_for(other)
		if change_scene_to_file(scene) != OK:
			printerr("capture-thumbnails: cannot open %s" % scene)
			failures += 1
			continue
		await process_frame
		var shell := root.get_node_or_null("DemoShell") as CanvasLayer
		if shell != null:
			shell.visible = false
		await create_timer(_seconds).timeout
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		image.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_LANCZOS)
		var path := _folder(entry).path_join(FILE)
		var saved := image.save_png(path)
		if saved != OK:
			printerr("capture-thumbnails: cannot write %s (%s)" % [path, error_string(saved)])
			failures += 1
			continue
		print("%s -> %s" % [scene, path])
	quit(1 if failures > 0 else 0)


## Sets `thumbnail` on every entry whose folder has an imported thumbnail.png. Returns the exit code.
func _link_thumbnails() -> int:
	var failures := 0
	for entry in _entries():
		var path := _folder(entry).path_join(FILE)
		if not ResourceLoader.exists(path):
			continue
		var texture := load(path) as Texture2D
		if texture == null:
			printerr("capture-thumbnails: %s is not imported as a texture" % path)
			failures += 1
			continue
		if entry.thumbnail == texture:
			continue
		entry.thumbnail = texture
		var saved := ResourceSaver.save(entry, entry.resource_path)
		if saved != OK:
			printerr("capture-thumbnails: cannot save %s (%s)" % [entry.resource_path, error_string(saved)])
			failures += 1
			continue
		print("%s: thumbnail %s" % [entry.resource_path, path])
	return 1 if failures > 0 else 0


static func _folder(entry: DemoEntry) -> String:
	return entry.resource_path.get_base_dir()
