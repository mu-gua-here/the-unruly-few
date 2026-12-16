extends Node3D
class_name PlayerTorch

## The torch the player carries (a child of Player in player.tscn). Equipped from the inventory bar.
## It burns brighter the darker it gets, goes out in water, and is lowered while asleep, collapsed or dead.

## Where the torch is held: x = right of the camera, y = up, z = the way the camera looks
@export var hand_offset := Vector3(0.75, 0.2, 0.55)
## Light strength by day (barely visible) and at night
@export var day_energy := 0.6
@export var night_energy := 3.0
## How much the light wobbles (0 = steady)
@export_range(0.0, 1.0) var flicker := 0.25
@export var flame: GPUParticles3D
@export var light: OmniLight3D

var equipped := false
var lit := false

var _player: Carrier
var _view: Node3D
var _time := randf() * 10.0
var _swing_t := 0.0


func _ready() -> void:
	_player = get_parent() as Carrier
	_apply_lit()


func set_equipped(on: bool) -> void:
	if on == equipped:
		return
	equipped = on
	set_lit(on)


func set_lit(on: bool) -> void:
	if on == lit:
		return
	if on and not _can_hold():
		return
	lit = on
	if not lit:
		_swing_t = 0.0
	_apply_lit()
	Audio.play("sounds/toggle.ogg", -25)


func swing() -> void:
	if lit:
		_swing_t = 1.0


func _apply_lit() -> void:
	visible = lit
	if flame != null:
		flame.emitting = lit
	if light != null:
		light.visible = lit


func _can_hold() -> bool:
	if _player == null:
		return false
	return not (_flag("is_dead") or _flag("collapsed") or _flag("is_resting") or _player.is_in_fluid())


## A bool property of the player; a property it doesn't have counts as false
func _flag(property: String) -> bool:
	var value = _player.get(property)
	return value is bool and value


func _process(delta: float) -> void:
	if equipped and not lit and _can_hold():
		set_lit(true)
	if not lit:
		return
	if not _can_hold():
		set_lit(false) # out in the water, asleep...
		return
	_time += delta
	_swing_t = maxf(_swing_t - delta * 6.0, 0.0)
	_place_in_hand()
	if light != null:
		var shake := 0.5 * sin(_time * 13.0) + 0.5 * sin(_time * 7.3 + 1.7)
		light.light_energy = lerpf(day_energy, night_energy, _darkness()) * (1.0 + flicker * shake * 0.5)


## 0 in full daylight, 1 at night (follows the sun's height in the DayNightCycle)
func _darkness() -> float:
	var cycle := Globals.day_night as DayNightCycle
	if cycle == null:
		return 1.0
	return clampf(inverse_lerp(0.35, -0.1, cycle.sun_height()), 0.0, 1.0)


func _place_in_hand() -> void:
	if _view == null or not is_instance_valid(_view):
		_view = get_tree().get_first_node_in_group("view") as Node3D
	var yaw := _view.rotation.y if _view != null else 0.0
	var forward := Vector3.FORWARD.rotated(Vector3.UP, yaw)
	var right := Vector3.RIGHT.rotated(Vector3.UP, yaw)
	var swing_arc := sin(_swing_t * PI)
	position = right * hand_offset.x + Vector3.UP * hand_offset.y + forward * (hand_offset.z + swing_arc * 0.35)
	basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -swing_arc * 0.9)
