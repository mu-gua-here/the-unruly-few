extends Node3D
class_name FeedbackBoard

## The feedback board: a weathered grey board standing beside the notice board, where the citizens leave their grumbles and praise.
## Stand close and press E to read them (opens the FeedbackWindow, which finds itself via the "feedback_window" group).
## The notice board is where the player talks TO the citizens; this one is where the citizens talk back.
## A line over the board shows how many things the citizens are unhappy about while the player is near.

signal opened

## How close the player must stand (3D distance from the board's centre) to read it
@export var reach := 2.5
## Within this flat distance of the player the "N complaints" line is shown over the board
@export var status_range := 28.0
## Only citizens within this flat distance of the board can speak up in the feedback window (and so add to the complaint count)
@export var comment_range := 10.0
## Seconds between looks at the citizens' mood for the status line
const STATUS_INTERVAL := 2.0
const BEACON_FONT := preload("res://fonts/lilita_one_regular.ttf")
const PROMPT_Y := 3.3
const FADE_SPEED := 6.0

const STATUS_Y := 4.0
const STATUS_PAD_X := 0.36
const STATUS_PAD_Y := 0.22
const FRAME_BORDER := 0.14
const READ_GAP_Y := 0.14
const READ_PAD_X := 0.26
const READ_PAD_Y := 0.14
const BEACON_GAP_Y := 0.42
const COLOR_WARN := Color(1.0, 0.88, 0.36, 1.0)
const COLOR_CRIT := Color(1.0, 0.42, 0.36, 1.0)
const COLOR_SEP := Color(0.95, 0.88, 0.78, 0.9)
const COLOR_READ := Color(0.95, 0.96, 1.0, 1.0)

@onready var _hint: Label3D = $Hint
@onready var _status: Label3D = get_node_or_null("Status")
@onready var _status_back: MeshInstance3D = get_node_or_null("StatusBack")
@onready var _status_frame: MeshInstance3D = get_node_or_null("StatusFrame")

var _prompt_alpha := 0.0
var _status_timer := 0.0
var _problems := 0
var _warnings := 0
var _criticals := 0
var _total_lines := 0
var _status_sep: Label3D = null
var _status_crit: Label3D = null
var _read_label: Label3D = null
var _read_back: MeshInstance3D = null
var _read_frame: MeshInstance3D = null
var _last_status_key := ""
var _status_height := 0.68
var _read_height := 0.48
var _has_been_opened := false
var _beacon: Label3D = null

func _ready() -> void:
	add_to_group("feedback_board")
	_hint.visible = false
	if _status_back != null and _status_back.mesh is QuadMesh:
		_status_back.mesh = (_status_back.mesh as QuadMesh).duplicate()
		_status_back.visible = false
	if _status_frame != null and _status_frame.mesh is QuadMesh:
		_status_frame.mesh = (_status_frame.mesh as QuadMesh).duplicate()
		if _status_frame.mesh.material != null:
			_status_frame.mesh.material = _status_frame.mesh.material.duplicate()
		_status_frame.visible = false
	if _status != null:
		_status.visible = false
		_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_status_sep = _status.duplicate() as Label3D
		_status_sep.name = "StatusSep"
		_status_sep.modulate = COLOR_SEP
		_status_sep.visible = false
		add_child(_status_sep)
		_status_crit = _status.duplicate() as Label3D
		_status_crit.name = "StatusCritical"
		_status_crit.modulate = COLOR_CRIT
		_status_crit.visible = false
		add_child(_status_crit)
		_read_label = _status.duplicate() as Label3D
		_read_label.name = "ReadPromptLabel"
		_read_label.text = "[E] Read"
		_read_label.font_size = 34
		_read_label.outline_size = 8
		_read_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_read_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_read_label.modulate = COLOR_READ
		_read_label.visible = false
		add_child(_read_label)
		_read_back = _make_billboard_quad("ReadPromptBack", Color(0.14, 0.16, 0.2, 0.88), 1)
		_read_frame = _make_billboard_quad("ReadPromptFrame", Color(0.55, 0.65, 0.78, 0.92), 0)
		add_child(_read_frame)
		add_child(_read_back)
	_beacon = Label3D.new()
	_beacon.name = "FirstRunBeacon"
	_beacon.text = "!" # the game font has no arrow glyphs, and a missing glyph in a Label3D errors on web
	_beacon.font = BEACON_FONT
	_beacon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_beacon.no_depth_test = true
	_beacon.pixel_size = 0.011
	_beacon.font_size = 56
	_beacon.outline_size = 10
	_beacon.modulate = Color(1.0, 0.85, 0.42, 0.95)
	_beacon.outline_modulate = Color(0.24, 0.09, 0.05, 0.9)
	_beacon.render_priority = 4
	_beacon.outline_render_priority = 3
	_beacon.position = Vector3(0.0, 4.9, 0.0)
	add_child(_beacon)

func _make_billboard_quad(node_name: String, color: Color, priority: int) -> MeshInstance3D:
	var mat := StandardMaterial3D.new()
	mat.render_priority = priority
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	var quad := QuadMesh.new()
	quad.material = mat
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.mesh = quad
	mi.visible = false
	return mi

func _process(delta: float) -> void:
	var near := _is_closest_board_in_reach() and not _editor_open()
	_prompt_alpha = move_toward(_prompt_alpha, 1.0 if near else 0.0, delta * FADE_SPEED)
	_update_prompt()
	_status_timer -= delta
	if _status_timer <= 0.0:
		_status_timer = STATUS_INTERVAL
		_refresh_status()
	_update_status()

func _unhandled_key_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_E:
		return
	if not _is_closest_board_in_reach() or _editor_open():
		return
	get_viewport().set_input_as_handled()
	open_feedback()

## Opens the feedback window
func open_feedback() -> void:
	var window = get_tree().get_first_node_in_group("feedback_window")
	if window == null:
		push_warning("FeedbackBoard: no feedback window in the scene (expected a node in group \"feedback_window\").")
		return
	window.open()
	_has_been_opened = true
	if _beacon != null:
		_beacon.visible = false
	opened.emit()

## True while the player stands close enough to read the board and the window isn't already open (the touch HUD shows its
## "Read" button on this, since phones have no E key)
func can_open_now() -> bool:
	return _is_closest_board_in_reach() and not _editor_open()

func _editor_open() -> bool:
	var window = get_tree().get_first_node_in_group("feedback_window")
	return window != null and window.is_open()

func _player_within(distance: float) -> bool:
	var player = Globals.player
	if player == null:
		return false
	return player.global_position.distance_to(global_position) <= distance

func _is_closest_board_in_reach() -> bool:
	var player = Globals.player
	if player == null:
		return false
	var p_pos: Vector3 = player.global_position
	var my_dist_sq := p_pos.distance_squared_to(global_position)
	if my_dist_sq > reach * reach:
		return false
	for group in ["policy_board", "feedback_board"]:
		for node in get_tree().get_nodes_in_group(group):
			if node == self or not (node is Node3D) or not is_instance_valid(node):
				continue
			var other := node as Node3D
			var other_reach: float = float(other.get("reach")) if other.get("reach") != null else 0.0
			var other_dist_sq := p_pos.distance_squared_to(other.global_position)
			if other_dist_sq <= other_reach * other_reach and other_dist_sq < my_dist_sq:
				return false
	return true

func _update_prompt() -> void:
	var shown := _prompt_alpha > 0.01
	_hint.visible = shown
	if not shown:
		return
	_hint.position.y = PROMPT_Y + sin(Time.get_ticks_msec() * 0.003) * 0.06
	_hint.modulate.a = _prompt_alpha
	_hint.outline_modulate.a = _prompt_alpha

func _refresh_status() -> void:
	if Globals.online_client or not _player_within(status_range):
		return # the citizens only live in the host's world, and nobody far away needs the count
	var lines := CitizenFeedback.gather(Globals.builder as Builder, self)
	_total_lines = lines.size()
	_problems = 0
	_warnings = 0
	_criticals = 0
	for line in lines:
		var tone := int(line.get("tone", CitizenFeedback.Tone.GOOD))
		if tone == CitizenFeedback.Tone.WARN:
			_warnings += 1
			_problems += 1
		elif tone == CitizenFeedback.Tone.BAD:
			_criticals += 1
			_problems += 1

func complaint_count() -> int:
	return _problems

func _update_status() -> void:
	if _status == null:
		return
	var show_status := _total_lines > 0 and _problems > 0 and _player_within(status_range) and not _editor_open()
	_status.visible = show_status
	var both := show_status and _warnings > 0 and _criticals > 0
	if _status_sep != null:
		_status_sep.visible = both
	if _status_crit != null:
		_status_crit.visible = both
	if _status_back != null:
		_status_back.visible = show_status
	if _status_frame != null:
		_status_frame.visible = show_status
	if _read_label != null:
		_read_label.visible = show_status
	if _read_back != null:
		_read_back.visible = show_status
	if _read_frame != null:
		_read_frame.visible = show_status
	var bob := sin(Time.get_ticks_msec() * 0.0025) * 0.05
	var y := STATUS_Y + bob
	var read_y := y + _status_height * 0.5 + READ_GAP_Y + _read_height * 0.5
	if _beacon != null:
		var show_beacon := not _has_been_opened and not _editor_open()
		_beacon.visible = show_beacon
		if show_beacon:
			var t := Time.get_ticks_msec() * 0.004
			var base_y := (read_y + _read_height * 0.5 + BEACON_GAP_Y) if show_status else 3.65
			_beacon.position.y = base_y + sin(t) * 0.14
			_beacon.modulate.a = 0.7 + 0.3 * sin(t)
	if not show_status:
		return
	var status_key := "%d:%d" % [_warnings, _criticals]
	if status_key != _last_status_key:
		_last_status_key = status_key
		_layout_status_boxes()
	_status.position.y = y
	if _status_sep != null:
		_status_sep.position.y = y
	if _status_crit != null:
		_status_crit.position.y = y
	if _status_back != null:
		_status_back.position.y = y
	if _status_frame != null:
		_status_frame.position.y = y
	if _read_label != null:
		_read_label.position.y = read_y
	if _read_back != null:
		_read_back.position.y = read_y
	if _read_frame != null:
		_read_frame.position.y = read_y

func _layout_status_boxes() -> void:
	var font := _status.font
	var fsize := _status.font_size
	var px := _status.pixel_size
	var warn_text := "%d %s" % [_warnings, "warning" if _warnings == 1 else "warnings"]
	var sep_text := "  ·  "
	var crit_text := "%d critical" % _criticals
	var total_w_px := 0.0
	var max_h_px := float(font.get_height(fsize)) if font != null else float(fsize)
	if _warnings > 0 and _criticals > 0:
		var warn_sz := font.get_string_size(warn_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize) if font != null else Vector2(warn_text.length() * fsize * 0.55, max_h_px)
		var sep_sz := font.get_string_size(sep_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize) if font != null else Vector2(sep_text.length() * fsize * 0.45, max_h_px)
		var crit_sz := font.get_string_size(crit_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize) if font != null else Vector2(crit_text.length() * fsize * 0.55, max_h_px)
		total_w_px = warn_sz.x + sep_sz.x + crit_sz.x
		max_h_px = maxf(max_h_px, maxf(warn_sz.y, maxf(sep_sz.y, crit_sz.y)))
		var left_x := -total_w_px * 0.5
		_status.modulate = COLOR_WARN
		_status.text = warn_text
		_status.offset = Vector2(left_x, 0.0)
		if _status_sep != null:
			_status_sep.text = sep_text
			_status_sep.offset = Vector2(left_x + warn_sz.x, 0.0)
		if _status_crit != null:
			_status_crit.text = crit_text
			_status_crit.offset = Vector2(left_x + warn_sz.x + sep_sz.x, 0.0)
	elif _criticals > 0:
		var crit_sz := font.get_string_size(crit_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize) if font != null else Vector2(crit_text.length() * fsize * 0.55, max_h_px)
		total_w_px = crit_sz.x
		max_h_px = maxf(max_h_px, crit_sz.y)
		_status.modulate = COLOR_CRIT
		_status.text = crit_text
		_status.offset = Vector2(-total_w_px * 0.5, 0.0)
	else:
		var warn_sz := font.get_string_size(warn_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize) if font != null else Vector2(warn_text.length() * fsize * 0.55, max_h_px)
		total_w_px = warn_sz.x
		max_h_px = maxf(max_h_px, warn_sz.y)
		_status.modulate = COLOR_WARN
		_status.text = warn_text
		_status.offset = Vector2(-total_w_px * 0.5, 0.0)
	var inner_w := total_w_px * px + STATUS_PAD_X
	var inner_h := max_h_px * px + STATUS_PAD_Y
	_status_height = inner_h + FRAME_BORDER
	if _status_back != null and _status_back.mesh is QuadMesh:
		(_status_back.mesh as QuadMesh).size = Vector2(inner_w, inner_h)
	if _status_frame != null and _status_frame.mesh is QuadMesh:
		var fm := _status_frame.mesh as QuadMesh
		fm.size = Vector2(inner_w + FRAME_BORDER, _status_height)
		if fm.material is StandardMaterial3D:
			(fm.material as StandardMaterial3D).albedo_color = Color(0.86, 0.36, 0.25, 0.95) if _criticals > 0 else Color(0.95, 0.78, 0.28, 0.95)
	if _read_label != null:
		var rfsize := _read_label.font_size
		var rpx := _read_label.pixel_size
		var rtext := _read_label.text
		var rsz := font.get_string_size(rtext, HORIZONTAL_ALIGNMENT_LEFT, -1, rfsize) if font != null else Vector2(rtext.length() * rfsize * 0.55, float(rfsize))
		var read_inner_w := rsz.x * rpx + READ_PAD_X
		var read_inner_h := maxf(rsz.y, float(font.get_height(rfsize)) if font != null else float(rfsize)) * rpx + READ_PAD_Y
		_read_height = read_inner_h + FRAME_BORDER * 0.8
		if _read_back != null and _read_back.mesh is QuadMesh:
			(_read_back.mesh as QuadMesh).size = Vector2(read_inner_w, read_inner_h)
		if _read_frame != null and _read_frame.mesh is QuadMesh:
			(_read_frame.mesh as QuadMesh).size = Vector2(read_inner_w + FRAME_BORDER * 0.8, _read_height)
