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

@onready var _hint: Label3D = $Hint
@onready var _status: Label3D = get_node_or_null("Status")
@onready var _status_back: MeshInstance3D = get_node_or_null("StatusBack")
@onready var _status_frame: MeshInstance3D = get_node_or_null("StatusFrame")

var _prompt_alpha := 0.0
var _status_timer := 0.0
var _problems := 0
var _total_lines := 0
var _has_been_opened := false
var _beacon: Label3D = null

func _ready() -> void:
	add_to_group("feedback_board")
	_hint.visible = false
	if _status != null:
		_status.visible = false
	if _status_back != null:
		_status_back.visible = false
	if _status_frame != null:
		_status_frame.visible = false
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
	for line in lines:
		if not CitizenFeedback.is_working(line):
			_problems += 1

func complaint_count() -> int:
	return _problems

func _update_status() -> void:
	if _status == null:
		return
	var _show := _total_lines > 0 and _problems > 0 and _player_within(status_range) and not _editor_open()
	if _beacon != null:
		var show_beacon := not _has_been_opened and not _editor_open()
		_beacon.visible = show_beacon
		if show_beacon:
			var t := Time.get_ticks_msec() * 0.004
			_beacon.position.y = (4.85 if _show else 3.65) + sin(t) * 0.14
			_beacon.modulate.a = 0.7 + 0.3 * sin(t)
	_status.visible = _show
	if _status_back != null:
		_status_back.visible = _show
	if _status_frame != null:
		_status_frame.visible = _show
	if not _show:
		return
	var bob := sin(Time.get_ticks_msec() * 0.0025) * 0.05
	_status.position.y = 4.0 + bob
	if _status_back != null:
		_status_back.position.y = 4.0 + bob
	if _status_frame != null:
		_status_frame.position.y = 4.0 + bob
	_status.text = "%d %s  ·  [E] Read" % [_problems, "complaint" if _problems == 1 else "complaints"]
