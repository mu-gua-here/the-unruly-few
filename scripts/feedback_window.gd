extends Node
class_name FeedbackWindow

## The citizens' feedback window: opened from the Feedback Board in the settlement. Tabs: Not Working / Working Well (what the citizens
## standing near the board say right now) and Read (a log of every comment the player has already seen).
## A comment counts as seen once its tab has been looked at (the player switches away from it or closes the window).
## Updates live while open.

const PAUSE_ACTION := &"pause_menu" # project.godot input map
const REFRESH_EVERY := 1.0 # seconds between refreshes while open
const WINDOW_SCALE := 0.75 # the same as the policy editor and the research window
const READ_LOG_MAX := 40 # the Read tab keeps the newest this many comments
## The seen-set outlives the Read tab's list so a comment that scrolled out of it stays "read" while it is still being said, but it is
## capped too (oldest forgotten first) or speaker names would pile up in it for ever.
const READ_KEYS_MAX := 400
const TAB_PROBLEMS := 0
const TAB_GOOD := 1
const TAB_READ := 2

# Bubble palette: the same flat pastels as the praise / grumble notes on the board
const BUBBLE_INK := Color(0.2, 0.14, 0.1)
const NEW_TAG_COLOR := Color(1.0, 0.82, 0.35)
const BUBBLE_FILL := {
	CitizenFeedback.Tone.GOOD: Color(0.78, 0.92, 0.7),
	CitizenFeedback.Tone.WARN: Color(0.98, 0.86, 0.55),
	CitizenFeedback.Tone.BAD: Color(0.95, 0.65, 0.58),
}

@export var builder: Builder
## The little citizen picture beside each speech bubble (scenes/ui/citizen_portrait.tscn)
@export var portrait_scene: PackedScene

@onready var _layer: CanvasLayer = %Layer
@onready var _dim: ColorRect = %Dim
@onready var _center: Control = $Layer/Center
@onready var _title: Label = %Title
@onready var _close_button: Button = %CloseButton
@onready var _online_note: Label = %OnlineNote
@onready var _body: TabContainer = %Body
@onready var _problems_list: VBoxContainer = %ProblemsList
@onready var _good_list: VBoxContainer = %GoodList
@onready var _read_list: VBoxContainer = %ReadList

var _prev_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _was_shift_locked := false
var _refresh_timer := 0.0
var _last_signature := ""
var _prev_tab := TAB_PROBLEMS
var _problems: Array[Dictionary] = [] # what the two tabs show right now
var _good: Array[Dictionary] = []
var _read_log: Array[Dictionary] = [] # newest first
var _read_keys := {}


## The speech bubble's tail: a plain filled triangle in the bubble's colour, so bubble and tail read as one shape
class BubbleTail extends Control:
	var fill_color := Color.WHITE
	var point_left := true

	func _init(p_left: bool, fill: Color) -> void:
		point_left = p_left
		fill_color = fill
		custom_minimum_size = Vector2(16, 26)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var h := size.y
		var w := size.x
		var pts: PackedVector2Array
		if point_left:
			pts = PackedVector2Array([Vector2(w + 2.0, 1.0), Vector2(0.0, h * 0.5), Vector2(w + 2.0, h - 1.0)])
		else:
			pts = PackedVector2Array([Vector2(-2.0, 1.0), Vector2(w, h * 0.5), Vector2(-2.0, h - 1.0)])
		draw_colored_polygon(pts, fill_color)


func _ready() -> void:
	add_to_group("feedback_window")
	# Globals.is_gameplay_input_blocked() reads this group: the always-running nodes ignore their keys while a window is open
	add_to_group("gameplay_input_blocker")
	_layer.visible = false
	_center.scale = Vector2.ONE * WINDOW_SCALE
	_center.resized.connect(_update_center_pivot)
	_update_center_pivot.call_deferred()
	PolicyCatalog.tint(_title, PolicyCatalog.COLOR_KEYWORD)
	_dim.gui_input.connect(_on_dim_gui_input)
	_close_button.pressed.connect(close)
	_body.tab_changed.connect(_on_tab_changed)


func _update_center_pivot() -> void:
	_center.pivot_offset = _center.size * 0.5


func _view() -> Node:
	return get_tree().get_first_node_in_group("view")


func is_open() -> bool:
	return _layer.visible


## Called by the Feedback Board
func open() -> void:
	if is_open():
		return
	for blocker in get_tree().get_nodes_in_group("gameplay_input_blocker"):
		if blocker != self and blocker.has_method("is_open") and bool(blocker.call("is_open")):
			return # the pause menu or another window is already showing
	_prev_mouse_mode = Input.mouse_mode
	var view := _view()
	_was_shift_locked = view != null and bool(view.get("shift_locked"))
	Globals.cancel_gameplay_input()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_online_note.visible = Globals.online_client
	_body.visible = not Globals.online_client
	_layer.visible = true
	_prev_tab = _body.current_tab
	_last_signature = ""
	_refresh()
	_refresh_timer = REFRESH_EVERY


func close() -> void:
	if not is_open():
		return
	_mark_tab_read(_body.current_tab)
	_layer.visible = false
	# The camera drops its pointer lock on its own once the cursor is freed: put it back through the camera (see ResearchWindow)
	var view := _view()
	if _was_shift_locked and view != null and view.has_method("set_shift_lock"):
		view.call("set_shift_lock", true)
	else:
		Input.mouse_mode = _prev_mouse_mode


func _input(event: InputEvent) -> void:
	if not is_open() or not event is InputEventKey or not event.pressed or event.echo:
		return
	var key := event as InputEventKey
	var is_e := key.keycode == KEY_E and not key.alt_pressed and not key.ctrl_pressed and not key.meta_pressed
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed(PAUSE_ACTION) or is_e:
		close()
		get_viewport().set_input_as_handled()


## While open nothing underneath should react (only matters where the tree isn't paused: hosting a world)
func _unhandled_input(_event: InputEvent) -> void:
	if is_open():
		get_viewport().set_input_as_handled()


func _on_dim_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		close()


func _process(delta: float) -> void:
	if not is_open():
		return
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = REFRESH_EVERY
	_refresh()


# --- Seen / read ----------------------------------------------------------------------------------------------------

static func _line_key(line: Dictionary) -> String:
	return "%s|%s|%s" % [line.get("topic", ""), line.get("text", ""), line.get("speaker_name", "")]


func _is_read(line: Dictionary) -> bool:
	return _read_keys.has(_line_key(line))


func _unread_count(lines: Array[Dictionary]) -> int:
	var count := 0
	for line in lines:
		if not _is_read(line):
			count += 1
	return count


## Leaving a tab (or closing the window on it) means its comments have been seen: they go into the Read log
func _mark_tab_read(tab: int) -> void:
	var lines: Array[Dictionary] = []
	if tab == TAB_PROBLEMS:
		lines = _problems
	elif tab == TAB_GOOD:
		lines = _good
	for line in lines:
		var key := _line_key(line)
		if _read_keys.has(key):
			continue
		_read_keys[key] = true
		_read_log.push_front(line.duplicate())
	while _read_log.size() > READ_LOG_MAX:
		_read_log.pop_back()
	while _read_keys.size() > READ_KEYS_MAX:
		_read_keys.erase(_read_keys.keys()[0]) # Dictionaries keep insertion order, so this is the oldest key
	_last_signature = ""


func _on_tab_changed(tab: int) -> void:
	_mark_tab_read(_prev_tab)
	_prev_tab = tab
	_refresh()


# --- Speech bubbles & tabs ------------------------------------------------------------------------------------------

func _refresh() -> void:
	var board := get_tree().get_first_node_in_group("feedback_board") as FeedbackBoard
	var lines := CitizenFeedback.gather(builder, board)
	var sig := str(lines) + "|" + str(_read_keys.size())
	if sig == _last_signature:
		return
	_last_signature = sig

	_problems = []
	_good = []
	for line in lines:
		if CitizenFeedback.is_working(line):
			_good.append(line)
		else:
			_problems.append(line)

	_body.set_tab_title(TAB_PROBLEMS, _tab_title("Not Working", _problems))
	_body.set_tab_title(TAB_GOOD, _tab_title("Working Well", _good))
	_body.set_tab_title(TAB_READ, "Read (%d)" % _read_log.size())

	var nobody := "Nobody is close enough to the board to speak up. The citizens have to be nearby to be heard."
	_populate_list(_problems_list, _problems, nobody if lines.is_empty() else "Nothing to complain about right now.", false)
	_populate_list(_good_list, _good, nobody if lines.is_empty() else "Nothing is going well yet.", false)
	_populate_list(_read_list, _read_log, "Nothing read yet. Comments you have seen are kept here.", true)


func _tab_title(title: String, lines: Array[Dictionary]) -> String:
	var fresh := _unread_count(lines)
	if fresh > 0:
		return "%s (%d, %d new)" % [title, lines.size(), fresh]
	return "%s (%d)" % [title, lines.size()]


func _populate_list(container: VBoxContainer, items: Array[Dictionary], empty_msg: String, muted: bool) -> void:
	for child in container.get_children():
		child.queue_free()
	if items.is_empty():
		var empty_label := Label.new()
		empty_label.text = empty_msg
		empty_label.add_theme_font_size_override("font_size", 21)
		empty_label.add_theme_color_override("font_color", PolicyCatalog.COLOR_MUTED)
		empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		container.add_child(empty_label)
		return
	for i in items.size():
		container.add_child(_build_speech_row(items[i], i, muted))


func _tone_fill(tone: int) -> Color:
	return BUBBLE_FILL.get(tone, BUBBLE_FILL[CitizenFeedback.Tone.GOOD])


func _build_speech_row(line: Dictionary, index: int, muted: bool) -> Control:
	var avatar_on_left := (index % 2 == 0)
	var tone: int = int(line.get("tone", CitizenFeedback.Tone.GOOD))
	var fill := _tone_fill(tone)
	var is_new := not muted and not _is_read(line)

	var speaker_name := String(line.get("speaker_name", "Citizen"))
	var speaker_job := String(line.get("speaker_job", ""))
	var speaker_color: Color = line.get("speaker_color", fill)

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.theme = _body.theme
	row.add_theme_constant_override("separation", 0)
	if muted:
		row.modulate = Color(1, 1, 1, 0.72)

	var avatar_col := _build_avatar(speaker_name, speaker_job, speaker_color, fill, is_new)
	var bubble := _build_bubble(String(line.get("text", "")), fill)
	var tail := BubbleTail.new(avatar_on_left, fill)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(6, 0)
	var side_spacer := Control.new()
	side_spacer.custom_minimum_size = Vector2(72, 0)

	if avatar_on_left:
		row.add_child(avatar_col)
		row.add_child(gap)
		row.add_child(tail)
		row.add_child(bubble)
		row.add_child(side_spacer)
	else:
		row.add_child(side_spacer)
		row.add_child(bubble)
		row.add_child(tail)
		row.add_child(gap)
		row.add_child(avatar_col)
	return row


func _build_avatar(speaker_name: String, speaker_job: String, speaker_color: Color, ring_color: Color, is_new: bool) -> Control:
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(96, 0)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_theme_constant_override("separation", 4)

	if portrait_scene != null:
		var portrait := portrait_scene.instantiate() as CitizenPortrait
		portrait.setup(speaker_color, ring_color)
		box.add_child(portrait)

	var name_lbl := Label.new()
	name_lbl.text = speaker_name
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_lbl.add_theme_font_size_override("font_size", 15)
	name_lbl.add_theme_color_override("font_color", Color(0.95, 0.93, 0.88))
	box.add_child(name_lbl)

	if speaker_job != "":
		var job_lbl := Label.new()
		job_lbl.text = speaker_job
		job_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		job_lbl.add_theme_font_size_override("font_size", 12)
		job_lbl.add_theme_color_override("font_color", PolicyCatalog.COLOR_MUTED)
		box.add_child(job_lbl)

	if is_new:
		var new_lbl := Label.new()
		new_lbl.text = "NEW"
		new_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		new_lbl.add_theme_font_size_override("font_size", 13)
		new_lbl.add_theme_color_override("font_color", NEW_TAG_COLOR)
		box.add_child(new_lbl)

	return box


## A flat, outline-free bubble in the tone's pastel with a darker slab along the bottom edge (like a chunky low-poly extrusion)
func _build_bubble(text: String, fill: Color) -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = fill.darkened(0.25)
	style.border_width_bottom = 6
	style.set_corner_radius_all(26)
	style.corner_detail = 14
	style.anti_aliasing = true
	style.anti_aliasing_size = 1.0
	style.content_margin_left = 22
	style.content_margin_right = 22
	style.content_margin_top = 14
	style.content_margin_bottom = 14
	panel.add_theme_stylebox_override("panel", style)

	var label := RichTextLabel.new()
	label.bbcode_enabled = false
	label.fit_content = true
	label.scroll_active = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("normal_font_size", 21)
	label.add_theme_color_override("default_color", BUBBLE_INK)
	label.text = "\"%s\"" % text
	panel.add_child(label)

	return panel
