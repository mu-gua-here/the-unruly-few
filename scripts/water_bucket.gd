extends ResourceProp
class_name WaterBucket

## A bucket is an ordinary pick-up prop (like the torch). It fills when it is in a water body (lying in it, or carried by
## somebody who is wading), and one use empties it: drink it, or splash it on a fire. The server owns `filled`.

const CARRY_STACK_HEIGHT := 0.72

## The water surface shown inside a full bucket
@export var water_disc: Node3D
## Burst of drops thrown at whatever is splashed
@export var splash: GPUParticles3D

var filled := false


func _ready() -> void:
	if not has_meta("resource_type"):
		set_meta("resource_type", "bucket")
	super._ready()
	_apply_filled()


func carry_stack_height() -> float:
	return CARRY_STACK_HEIGHT


func carry_to(target: Vector3, forward: Vector3 = Vector3.FORWARD, carrier: PhysicsBody3D = null) -> void:
	var flat := Vector3(forward.x, 0.0, forward.z)
	if flat.length() > 0.001:
		flat = flat.normalized()
		var yaw := atan2(-flat.x, -flat.z)
		var target_rot := Quaternion(Vector3.UP, yaw)
		var delta := get_physics_process_delta_time() if Engine.is_in_physics_frame() else get_process_delta_time()
		global_basis = Basis(global_basis.get_rotation_quaternion().slerp(target_rot, 1.0 - exp(-CARRY_TURN_RATE * delta)))
	super.carry_to(target, forward, carrier)


static func under_water(node: Node, point: Vector3) -> bool:
	var area := node.get_tree().get_first_node_in_group("water_body") as FluidArea3D
	return area != null and point.y <= area.get_surface_height(point)


func set_filled(on: bool) -> void:
	if on == filled:
		return
	filled = on
	_apply_filled()


func _apply_filled() -> void:
	if water_disc != null:
		water_disc.visible = filled


func _physics_process(delta: float) -> void:
	super._physics_process(delta)
	if not is_puppet and not held and not collected and not filled and under_water(self, global_position):
		set_filled(true)


## Throws the water from the bucket towards `target` (visual only)
func play_splash(target: Vector3) -> void:
	if splash == null:
		return
	var from := global_position + Vector3.UP * 0.6
	var aim := target + Vector3.UP * 1.5
	splash.global_position = from
	if from.distance_to(aim) > 0.1:
		splash.look_at(aim, Vector3.UP)
	splash.restart()
