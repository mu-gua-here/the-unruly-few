extends ResourceProp
class_name WaterBucket

## A bucket is an ordinary pick-up prop (like the torch). It fills when it is in a water body (lying in it, or carried by
## somebody who is wading), and one use empties it: drink it, or splash it on a fire. The server owns `filled`.

## The water surface shown inside a full bucket
@export var water_disc: Node3D
## Burst of drops thrown at whatever is splashed
@export var splash: GPUParticles3D

var filled := false


func _ready() -> void:
	super._ready()
	_apply_filled()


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
	var from := global_position + Vector3.UP * 0.3
	var aim := target + Vector3.UP * 1.5
	splash.global_position = from
	if from.distance_to(aim) > 0.1:
		splash.look_at(aim, Vector3.UP)
	splash.restart()
