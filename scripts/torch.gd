extends ResourceProp
class_name PlayerTorch

## The torch is an ordinary pick-up prop: the same node lies on the ground, is carried upright beside its holder and is
## seen by every player. It is lit by holding the ignite key near an active flame, and goes out when thrown away (or in
## water). The server owns `lit`; clients receive it with the prop state (WorldSync).

const LIGHT_REACH := 1.8 # metres beyond the flame's own burn radius that still counts as "at the flame"

## Where a carried torch is held: x = right, y = up, z = forward
@export var hold_offset := Vector3(0.6, 0.2, 0.15)
## The same while the ignite key is held (held out in front)
@export var reach_offset := Vector3(0.35, 0.35, 0.85)
## Light strength by day (barely visible) and at night
@export var day_energy := 0.6
@export var night_energy := 3.0
## How much the light wobbles (0 = steady)
@export_range(0.0, 1.0) var flicker := 0.25
@export var flame: GPUParticles3D
@export var light: OmniLight3D

var lit := false
var reaching := false # the holder has the ignite key down
var light_progress := 0.0 # 0..1 while being lit

var _fire_damage: FireDamage
var _reach_t := 0.0
var _time := randf() * 10.0


func _ready() -> void:
	_fire_damage = get_node_or_null("FireDamage") as FireDamage
	super._ready()
	_apply_lit()


func release(throw_velocity: Vector3 = Vector3.ZERO) -> void:
	super.release(throw_velocity)
	reaching = false
	set_lit(false) # thrown away: the flame goes out
	angular_velocity = Vector3(randf_range(-4.0, 4.0), randf_range(-1.5, 1.5), randf_range(-4.0, 4.0))


func become_authoritative() -> void:
	super.become_authoritative()
	reaching = false
	if not held:
		set_lit(false) # whoever carried it on the old host has dropped it


func set_lit(on: bool) -> void:
	if on == lit:
		return
	lit = on
	light_progress = 0.0
	_apply_lit()


## Moves a carried torch to its holder's right side, upright; tipped forward and held out while `reaching`
func carry_beside(holder_pos: Vector3, forward: Vector3, carrier: PhysicsBody3D = null) -> void:
	var flat := Vector3(forward.x, 0.0, forward.z)
	flat = flat.normalized() if flat.length() > 0.001 else Vector3.FORWARD
	var delta := get_physics_process_delta_time() if Engine.is_in_physics_frame() else get_process_delta_time()
	_reach_t = move_toward(_reach_t, 1.0 if reaching else 0.0, delta * 5.0)
	var offset := hold_offset.lerp(reach_offset, _reach_t)
	if carrier != null and _fire_damage != null:
		_fire_damage.immune = carrier
	var yaw := atan2(-flat.x, -flat.z)
	global_basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -_reach_t * 1.1) # before carry_to, which sets the scale
	carry_to(holder_pos + flat.cross(Vector3.UP) * offset.x + Vector3.UP * offset.y + flat * offset.z, flat, carrier)


## Something to light this torch from (bonfire, burning building, another lit torch) within reach, or null
func nearby_flame() -> FireDamage:
	for node in get_tree().get_nodes_in_group("flame"):
		var other := node as FireDamage
		if other == null or other == _fire_damage or not other.is_burning():
			continue
		var gap := other.source.global_position - global_position
		if Vector2(gap.x, gap.z).length() <= other.radius + LIGHT_REACH and absf(gap.y) <= FireDamage.HEIGHT_REACH:
			return other
	return null


func _apply_lit() -> void:
	if flame != null:
		flame.emitting = lit
		flame.visible = lit
	if light != null:
		light.visible = lit
	if _fire_damage != null:
		_fire_damage.process_mode = Node.PROCESS_MODE_INHERIT if lit else Node.PROCESS_MODE_DISABLED


func _process(delta: float) -> void:
	_tick_lighting(delta)
	if not lit or light == null:
		return
	_time += delta
	var shake := 0.5 * sin(_time * 13.0) + 0.5 * sin(_time * 7.3 + 1.7)
	light.light_energy = lerpf(day_energy, night_energy, _darkness()) * (1.0 + flicker * shake * 0.5)


## Runs on the server (which lights the torch) and on the holder's client (which only shows the progress).
## Takes as long as the flame's own FireDamage.ignite_seconds.
func _tick_lighting(delta: float) -> void:
	var source: FireDamage = nearby_flame() if reaching and not lit and (held or is_puppet) else null
	if source == null:
		light_progress = 0.0
		return
	light_progress = minf(light_progress + delta / maxf(source.ignite_seconds, 0.1), 1.0)
	if light_progress >= 1.0 and not is_puppet:
		set_lit(true)


## 0 in full daylight, 1 at night (follows the sun's height in the DayNightCycle)
func _darkness() -> float:
	var cycle := Globals.day_night as DayNightCycle
	if cycle == null:
		return 1.0
	return clampf(inverse_lerp(0.35, -0.1, cycle.sun_height()), 0.0, 1.0)
