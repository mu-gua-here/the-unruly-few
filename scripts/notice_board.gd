extends Node3D
class_name NoticeBoard

## The wooden tribal notice board near spawn: the physical entry point to the policy editor
## (see Policy_System_Design: the editor is reached through an era-appropriate centrepiece in the settlement).
## Stand close and press E to read the notices (opens the PolicyEditor, which finds itself via the
## "policy_editor" group). `opened` fires whenever the editor is opened from here.
##
## The board is also where the rules REACH the citizens: a passed rule only binds a citizen once they have stood in the
## GATHERING ZONE (see PolicyEngine.announce / _is_hearing_spot), which is why the dawn / dusk gathering matters. Distance to the
## board no longer counts; `hearing_radius` is only a fallback used while no gathering zone has been painted.
## It shows what it needs with a beam of light: a steady glow when all is well, a bright call to action before the player's
## first law, a warmer pulse while some citizens have not heard the latest rules, and a fierce one while an assembly is on.

signal opened

## How close the player must stand (3D distance from the board's centre) to read the notices
@export var reach := 2.5
## Fallback only: how close a citizen must stand (flat distance) to hear the rules while NO gathering zone exists
@export var hearing_radius := 4.5
## Within this flat distance of the player the "N citizens haven't heard" line is shown over the board
@export var status_range := 28.0

const PROMPT_Y := 3.6
const FADE_SPEED := 6.0
const AWARENESS_INTERVAL := 0.5
const COLOR_IDLE := Color(1.0, 0.82, 0.38)
const COLOR_FIRST_RUN := Color(1.0, 0.88, 0.45)
const COLOR_WAITING := Color(1.0, 0.62, 0.25)
const COLOR_ASSEMBLY := Color(1.0, 0.38, 0.2)

@onready var _hint: Label3D = $Hint
@onready var _prompt_back: MeshInstance3D = get_node_or_null("PromptBack")
@onready var _prompt_frame: MeshInstance3D = get_node_or_null("PromptFrame")
@onready var _status: Label3D = get_node_or_null("Status")
@onready var _status_back: MeshInstance3D = get_node_or_null("StatusBack")
@onready var _status_frame: MeshInstance3D = get_node_or_null("StatusFrame")
@onready var _beam: MeshInstance3D = get_node_or_null("Beam")
@onready var _light: OmniLight3D = get_node_or_null("BeamLight")

var _beam_material: ShaderMaterial = null
var _beam_color := COLOR_IDLE
var _beam_intensity := 0.5
var _beam_pulse := 0.8
var _light_energy := 0.5
var _prompt_alpha := 0.0
var _awareness_timer := 0.0
var _uninformed := 0
var _total := 0

func _ready() -> void:
	add_to_group("policy_board")
	if _beam != null and _beam.mesh is PrimitiveMesh:
		_beam_material = (_beam.mesh as PrimitiveMesh).material as ShaderMaterial
	_hint.visible = false
	if _prompt_back != null:
		_prompt_back.visible = false
	if _prompt_frame != null:
		_prompt_frame.visible = false
	if _status != null:
		_status.visible = false
	if _status_back != null:
		_status_back.visible = false
	if _status_frame != null:
		_status_frame.visible = false
	PolicyEngine.awareness_changed.connect(_refresh_awareness)
	_refresh_awareness()

func _process(delta: float) -> void:
	var near := _is_closest_board_in_reach() and not _editor_open()
	_prompt_alpha = move_toward(_prompt_alpha, 1.0 if near else 0.0, delta * FADE_SPEED)
	_update_prompt()
	_awareness_timer -= delta
	if _awareness_timer <= 0.0:
		_awareness_timer = AWARENESS_INTERVAL
		_refresh_awareness()
	_update_status()
	_update_beam(delta)

func _unhandled_key_input(event: InputEvent) -> void:
	if Globals.is_gameplay_input_blocked():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_E:
		return
	if not _is_closest_board_in_reach() or _editor_open():
		return
	get_viewport().set_input_as_handled()
	open_policy_editor()

## How far the player may stand from the board to use it (HoverOutline outlines it within this distance)
func get_reach() -> float:
	return reach

## Opens the policy editor
func open_policy_editor() -> void:
	var editor = get_tree().get_first_node_in_group("policy_editor")
	if editor == null:
		push_warning("NoticeBoard: no policy editor in the scene (expected a node in group \"policy_editor\").")
		return
	editor.open()
	opened.emit()

## Close enough to read the notices (what a citizen needs to learn the latest rules)
func is_within_hearing(pos: Vector3) -> bool:
	return pos.distance_to(global_position) <= hearing_radius

## Where a citizen called to the board walks to: just in front of it (the board faces its local +Z)
func reading_spot() -> Vector3:
	var front := global_transform.basis.z
	front.y = 0.0
	return global_position + front.normalized() * 2.6

func _editor_open() -> bool:
	var editor = get_tree().get_first_node_in_group("policy_editor")
	return editor != null and editor.is_open()

func _is_closest_board_in_reach() -> bool:
	return is_closest_board_in_reach(self, reach)

## True when the player is within `board`'s reach and no other board is nearer (shared with FeedbackBoard)
static func is_closest_board_in_reach(board: Node3D, board_reach: float) -> bool:
	var player = Globals.player
	if player == null:
		return false
	var p_pos: Vector3 = player.global_position
	var my_dist_sq := p_pos.distance_squared_to(board.global_position)
	if my_dist_sq > board_reach * board_reach:
		return false
	for group in ["policy_board", "feedback_board"]:
		for node in board.get_tree().get_nodes_in_group(group):
			if node == board or not (node is Node3D) or not is_instance_valid(node):
				continue
			var other := node as Node3D
			var other_reach: float = float(other.get("reach")) if other.get("reach") != null else 0.0
			var other_dist_sq := p_pos.distance_squared_to(other.global_position)
			if other_dist_sq <= other_reach * other_reach and other_dist_sq < my_dist_sq:
				return false
	return true


# --- The prompt, the status line and the beam --------------------------------------------------------------------

func _place(node: Node3D, y: float) -> void:
	if node != null:
		node.position.y = y

## "[E] Read the notices" on a little gold-framed plaque: fades in as the player walks up and bobs gently
func _update_prompt() -> void:
	var shown := _prompt_alpha > 0.01
	_hint.visible = shown
	if _prompt_back != null:
		_prompt_back.visible = shown
	if _prompt_frame != null:
		_prompt_frame.visible = shown
	if not shown:
		return
	var y := PROMPT_Y + sin(Time.get_ticks_msec() * 0.003) * 0.06
	_place(_hint, y)
	_place(_prompt_back, y)
	_place(_prompt_frame, y)
	_hint.modulate.a = _prompt_alpha
	_hint.outline_modulate.a = _prompt_alpha
	if _prompt_back != null:
		_prompt_back.transparency = 1.0 - _prompt_alpha
	if _prompt_frame != null:
		_prompt_frame.transparency = 1.0 - _prompt_alpha

func _refresh_awareness() -> void:
	var counts := PolicyEngine.awareness()
	_total = int(counts["total"])
	_uninformed = _total - int(counts["informed"])

func _assembly_on() -> bool:
	return PolicyEngine.assembly_left > 0.0 and PolicyEngine.assembly_urgency != PolicyEngine.Urgency.ROUTINE

## Over the board, only shown while an assembly is actively called
func _update_status() -> void:
	if _status == null:
		return
	var player = Globals.player
	var near := false
	if player != null:
		near = player.global_position.distance_to(global_position) <= status_range
	var _show := near and _assembly_on() and _uninformed > 0 and not _editor_open()
	_status.visible = _show
	if _status_back != null:
		_status_back.visible = _show
	if _status_frame != null:
		_status_frame.visible = _show
	if not _show:
		return
	var y := 4.5 + sin(Time.get_ticks_msec() * 0.0025) * 0.05
	_place(_status, y)
	_place(_status_back, y)
	_place(_status_frame, y)
	_status.text = "Assembly: %d of %d to arrive" % [_uninformed, _total]

## The beam eases towards what the board needs right now
func _update_beam(delta: float) -> void:
	if _beam_material == null:
		return
	var color := COLOR_IDLE
	var intensity := 0.5
	var pulse := 0.8
	var light := 0.5
	if _assembly_on():
		color = COLOR_ASSEMBLY
		intensity = 1.8
		pulse = 4.0
		light = 1.8
	elif PolicyEngine.board_version == 0:
		color = COLOR_FIRST_RUN # nothing passed yet: this is where the game starts
		intensity = 1.3
		pulse = 2.0
		light = 1.3
	elif _uninformed > 0:
		color = COLOR_WAITING
		intensity = 1.2
		pulse = 2.5
		light = 1.2
	var k := 1.0 - exp(-delta * 4.0)
	_beam_color = _beam_color.lerp(color, k)
	_beam_intensity = lerpf(_beam_intensity, intensity, k)
	_beam_pulse = lerpf(_beam_pulse, pulse, k)
	_light_energy = lerpf(_light_energy, light, k)
	_beam_material.set_shader_parameter("beam_color", _beam_color)
	_beam_material.set_shader_parameter("intensity", _beam_intensity)
	_beam_material.set_shader_parameter("pulse_speed", _beam_pulse)
	if _light != null:
		_light.light_energy = _light_energy
		_light.light_color = _beam_color
