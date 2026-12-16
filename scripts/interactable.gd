extends Node3D
class_name Interactable

## Base class for anything the player or a citizen can walk up to and work on: trees, bushes, stumps, and whatever
## comes later (rocks, workbenches...). It owns the "you can interact with me" marker and nothing else, so a
## subclass only has to say WHEN it can be interacted with (can_interact) and WHAT happens.
##
## Subclasses that override _ready() must call super._ready().

## Optional marker (a billboard Sprite3D in the scene, hidden by default). Shown while the player is within
## hint_distance of this object and can_interact() is true.
@export var interact_hint: Node3D
## How close (in 3D) the player / a citizen must be to work on this object. The hint shows at the same distance,
## so "hint showing" and "can interact" always agree (see Builder.get_gather_reach).
@export var hint_distance := 4.0

const HINT_CHECK_INTERVAL := 0.15 # seconds between distance checks (cheap, and there are many of these)
var _hint_timer := randf() * HINT_CHECK_INTERVAL # desync the objects so they don't all check on one frame

func _ready() -> void:
	add_to_group("interactable")
	if Engine.is_editor_hint():
		set_process(false)
		return
	set_process(interact_hint != null)
	if interact_hint != null:
		interact_hint.visible = false

## Override: false while there is nothing to do here right now (a bare bush). Hides the hint.
func can_interact() -> bool:
	return true

## How far away this can be worked on
func get_reach() -> float:
	return hint_distance

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	_hint_timer -= delta
	if _hint_timer > 0.0:
		return
	_hint_timer = HINT_CHECK_INTERVAL
	var player := Globals.player
	interact_hint.visible = player != null and can_interact() \
			and global_position.distance_squared_to(player.global_position) <= hint_distance * hint_distance
