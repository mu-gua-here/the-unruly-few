extends Node3D
class_name FeedbackBoard

## The feedback board: a weathered grey board standing beside the notice board, where the citizens leave their grumbles and praise.
## Stand close and press E to read them (opens the FeedbackWindow, which finds itself via the "feedback_window" group).
## The notice board is where the player talks TO the citizens; this one is where the citizens talk back.
## A line over the board shows how many things the citizens are unhappy about while the player is near.

signal opened

## How close the player must stand (flat distance from the board's centre) to read it
@export var reach := 3.5
## Within this flat distance of the player the "N complaints" line is shown over the board
@export var status_range := 16.0
## Only citizens within this flat distance of the board can speak up in the feedback window (and so add to the complaint count)
@export var comment_range := 10.0
## Seconds between looks at the citizens' mood for the status line
const STATUS_INTERVAL := 2.0
const PROMPT_Y := 3.3
const FADE_SPEED := 6.0

@onready var _hint: Label3D = $Hint
@onready var _status: Label3D = get_node_or_null("Status")

var _prompt_alpha := 0.0
var _status_timer := 0.0
var _problems := 0
var _total_lines := 0

func _ready() -> void:
	add_to_group("feedback_board")
	_hint.visible = false
	if _status != null:
		_status.visible = false

func _process(delta: float) -> void:
	var near := _player_within(reach) and not _editor_open()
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
	if not _player_within(reach) or _editor_open():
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
	opened.emit()

## True while the player stands close enough to read the board and the window isn't already open (the touch HUD shows its
## "Read" button on this, since phones have no E key)
func can_open_now() -> bool:
	return _player_within(reach) and not _editor_open()

func _editor_open() -> bool:
	var window = get_tree().get_first_node_in_group("feedback_window")
	return window != null and window.is_open()

func _player_within(distance: float) -> bool:
	var player = Globals.player
	if player == null:
		return false
	var offset: Vector3 = player.global_position - global_position
	return Vector2(offset.x, offset.z).length() <= distance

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

func _update_status() -> void:
	if _status == null:
		return
	_status.visible = _total_lines > 0 and _problems > 0 and _player_within(status_range) and not _editor_open()
	if not _status.visible:
		return
	_status.text = "The citizens have %d %s" % [_problems, "complaint" if _problems == 1 else "complaints"]
