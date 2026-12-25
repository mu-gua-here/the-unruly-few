extends Node3D

## Waiting room diorama (scenes/waiting_room_diorama.tscn): the camera sways around a tiny island and the boat bobs.
## Everything visible is a node in the scene; this only animates it.

@export var sway_degrees := 12.0 ## how far the camera swings to each side
@export var sway_speed := 0.15
@export var bob_height := 0.06
@export var bob_speed := 1.4

@onready var _pivot: Node3D = $CameraPivot
@onready var _boat_rig: Node3D = $BoatRig
@onready var _boat_y := _boat_rig.position.y

var _time := 0.0


func _process(delta: float) -> void:
	_time += delta
	_pivot.rotation.y = deg_to_rad(sway_degrees) * sin(_time * sway_speed)
	_boat_rig.position.y = _boat_y + sin(_time * bob_speed) * bob_height
