@icon("res://addons/cohors/icons/dev_console.svg")
class_name DevConsoleOverlay
extends CanvasLayer
## The developer console's in-game UI (#403): a log and an input line over the game, opened and closed
## with `toggle_key`. Enter runs the line on `console` (a DevConsole), Tab completes, Up and Down walk the
## history, Escape closes. While it is closed, a key bound with `bind` runs its line.
##
## Add it to the running scene and register commands on `console` (DevConsoleCommands for the framework's
## modules, DevConsole.register for the game's own). When DevConsole.is_available() is false (a release
## export without the `cohors/debug/console_in_release` project setting) the overlay builds no UI, takes no
## input and its console refuses every line, so registering commands costs nothing there.

## Emitted when the console opens or closes.
signal toggled(open: bool)

## Opens and closes the console. A key position, not a character: the key is matched by its
## `physical_keycode`, as on a US QWERTY keyboard, so the default (KEY_QUOTELEFT) is the key left of 1 on
## every layout, whatever it types there (backquote in the US, an apostrophe on a Brazilian ABNT2, a
## circumflex on a German one). An event without a physical key (KEY_NONE, as a test makes) is matched by
## its `keycode`. What the key types, dead keys included, is kept out of the input line.
@export var toggle_key: Key = KEY_QUOTELEFT
## Where every line run goes as CONSOLE_COMMAND (E-12); handed to `console`. Optional.
@export var events: EventChannel
## Height of the log above the input line, in lines of its font (the theme's `normal_font` and
## `normal_font_size` with `line_separation`). The log scrolls: it follows the newest line, and the mouse
## wheel scrolls back through the older ones (up to the console's `log_size`).
@export_range(1, 100, 1) var visible_lines := 14

var console := DevConsole.new()
## Whether this build may run the console; set it before the overlay enters the tree (tests do).
var available := DevConsole.is_available()

var _panel: PanelContainer
var _output: RichTextLabel
var _line: LineEdit
## While set, the character the toggle key types, which the first text entered after the console opened
## must not start with (a dead key's character arrives with the next key, or as IME text); see
## _strip_toggle_text.
var _toggle_char := ""
var _text_on_open := ""


func _ready() -> void:
	layer = 100
	set_process(false) # runs only while _guard_toggle_text waits for the line's first change
	console.enabled = available
	if not available:
		set_process_input(false)
		return
	if events != null:
		console.events = events
	_build()
	console.output_added.connect(_on_output_added)
	console.command_executed.connect(_on_command_executed) # `clear` empties the log without a new line
	_panel.visible = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		console.release()


## True when the UI exists and is shown.
func is_open() -> bool:
	return _panel != null and _panel.visible


func open() -> void:
	_set_open(true)


func close() -> void:
	_set_open(false)


func toggle() -> void:
	_set_open(not is_open())


## The text of the input line ("" without a UI).
func get_input_text() -> String:
	return _line.text if _line != null else ""


func set_input_text(text: String) -> void:
	_toggle_char = ""
	if _line != null:
		_line.text = text
		_line.caret_column = text.length()


## Runs what the input line holds and clears it.
func submit() -> void:
	if _line == null:
		return
	var line := _line.text
	_line.clear()
	console.execute(line)


## The text of the log view: the whole log, whose newest lines are on screen ("" without a UI).
func get_shown_text() -> String:
	return _output.text if _output != null else ""


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if _is_toggle_key(key):
		toggle()
		if is_open():
			_guard_toggle_text(key)
		get_viewport().set_input_as_handled()
		return
	if is_open():
		match key.keycode:
			KEY_TAB:
				set_input_text(console.complete(_line.text))
			KEY_UP:
				set_input_text(console.history_previous())
			KEY_DOWN:
				set_input_text(console.history_next())
			KEY_ESCAPE:
				close()
			_:
				return
		get_viewport().set_input_as_handled()
	elif console.run_binding(key.keycode):
		get_viewport().set_input_as_handled()


## Whether `event` is the toggle key: by its physical key, or by its keycode when it has none.
func _is_toggle_key(event: InputEventKey) -> bool:
	var code := event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	return code == toggle_key


func _process(_delta: float) -> void:
	_strip_toggle_text()


## The toggle key's event is handled here, so the line never gets it, but the character it types can still
## arrive afterwards: a dead key's comes with the next key ("´" then "h" gives "´h"), and IME text bypasses
## _input. Until the line's text first changes, a leading copy of that character is dropped from it.
func _guard_toggle_text(key: InputEventKey) -> void:
	var code := key.unicode if key.unicode != 0 else key.key_label
	if code < 32 or code >= KEY_SPECIAL:
		_toggle_char = ""
		return
	_toggle_char = char(code)
	_text_on_open = _line.text
	set_process(true)


func _strip_toggle_text() -> void:
	if _toggle_char.is_empty() or _line == null:
		set_process(false)
		return
	var text := _line.text
	if text == _text_on_open:
		return
	var start := 0
	while start < mini(text.length(), _text_on_open.length()) and text[start] == _text_on_open[start]:
		start += 1
	var added := text.length() - _text_on_open.length()
	if added >= _toggle_char.length() and text.substr(start).begins_with(_toggle_char):
		var caret := _line.caret_column
		_line.text = text.substr(0, start) + text.substr(start + _toggle_char.length())
		_line.caret_column = caret - _toggle_char.length() if caret > start else caret
	_toggle_char = ""
	set_process(false)


func _set_open(open_it: bool) -> void:
	if _panel == null or _panel.visible == open_it:
		return
	_panel.visible = open_it
	if open_it:
		_line.grab_focus()
	else:
		_line.release_focus()
		_toggle_char = ""
		set_process(false)
	toggled.emit(open_it)


func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "DevConsole"
	_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var box := VBoxContainer.new()
	# A RichTextLabel scrolls where a Label clips: with scroll_following the newest line stays on screen
	# whatever the font size and however the lines wrap (#506).
	_output = RichTextLabel.new()
	_output.bbcode_enabled = false # log lines are shown as typed
	_output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_output.scroll_following = true
	_output.theme_changed.connect(_fit_output_height)
	_line = LineEdit.new()
	_line.placeholder_text = "help, Tab completes, Up/Down history"
	_line.keep_editing_on_text_submit = true
	_line.text_submitted.connect(func(_text: String) -> void: submit())
	box.add_child(_output)
	box.add_child(_line)
	_panel.add_child(box)
	add_child(_panel)
	_fit_output_height()
	_refresh_output()


## Makes the log `visible_lines` lines of its font high; again when the theme changes.
func _fit_output_height() -> void:
	var font := _output.get_theme_font(&"normal_font")
	var size := _output.get_theme_font_size(&"normal_font_size")
	var line := font.get_height(size) + _output.get_theme_constant(&"line_separation")
	var margins := _output.get_theme_stylebox(&"normal").get_minimum_size().y
	_output.custom_minimum_size = Vector2(0, ceilf(visible_lines * line + margins))


func _on_output_added(_text: String) -> void:
	_refresh_output()


func _on_command_executed(_text: String, _ok: bool, _output_text: String) -> void:
	_refresh_output()


func _refresh_output() -> void:
	_output.text = "\n".join(console.get_log())
