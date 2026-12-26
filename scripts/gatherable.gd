extends Interactable
class_name Gatherable

## Base class for a free-standing object that yields a resource when worked on (a tree, a bush, later a rock).
## It registers itself with the Builder, so citizens and the player can gather it. It knows NOTHING about
## logs or fruit: each kind of gatherable is a subclass (ChoppableTree, FruitBush, ...) that overrides the hooks
## at the bottom. Builder only ever talks to these hooks, never to a specific kind.
## (A scene placed before the Builder is ready is picked up by the Builder's own start-up scan.)

## Gather stats for this object (resource_type, resource_yield, gather_time, energy_required...).
## Fill the Structure in the Inspector; it is shared by every instance of the scene.
@export var structure: Structure

## Where the progress bar floats. Drop a Marker3D just above the object in the scene and assign it here: it follows
## each instance's scale, so tall and short objects each get the bar at the right height.
@export var progress_anchor: Node3D
## Used only when no anchor is assigned.
@export var fallback_bar_height := 6.0

## What stands here once this object is used up (a stump for a tree, a trampled bush). Empty = simply removed.
@export var depleted_scene: PackedScene

func _ready() -> void:
	super._ready()
	add_to_group("gatherable")
	if structure == null:
		push_warning("Gatherable '%s' has no Structure assigned." % name)
		return
	if Globals.builder != null:
		Globals.builder.register_gatherable(self, structure)

func get_progress_position() -> Vector3:
	if progress_anchor != null:
		return progress_anchor.global_position
	return global_position + Vector3.UP * fallback_bar_height

func can_interact() -> bool:
	return not is_depleted()

# --- Hooks for subclasses --------------------------------------------------------------------------------------------

## The two kinds of resource. Easy ones (true: hay) come away with a single left click. Sturdy ones (false: trees,
## bushes) have to be struck with the attack / destroy keys until they give way.
func harvests_on_click() -> bool:
	return false

## Nothing left to gather right now (a bare bush, or a regrows_in_place() gatherable waiting to regrow). Depleted objects are
## skipped by citizens and show no hint.
func is_depleted() -> bool:
	return false

## Citizens gather this by picking (one item per gather_time, no progress bar, the object stays standing) instead of
## working it down to nothing. The player still works it down with hold-click.
func is_pick_only() -> bool:
	return false

## When used up, does depleted_scene grow back into this object after Builder.tree_regrow_days? (a stump: yes)
func regrows_after_depletion() -> bool:
	return false

## Progress 0..1 of the player/citizen working it down. Update visuals (a tree could shake, a bush drop leaves).
func on_gather_progress(_progress: float) -> void:
	pass

## Whether the object holds items that physically fall off it as it is worked on (fruit hanging on a bush), instead of
## the Builder spawning the secondary resource from nowhere.
func has_hanging_drops() -> bool:
	return false

## The world positions of the hanging items that let go while progress goes from `prev` to `new` (the Builder spawns a real
## prop from each). Only used when has_hanging_drops().
func take_hanging_drops(_prev: float, _new: float) -> Array[Vector3]:
	return []

## Called by the Builder about once a second (server / offline) with the in-game days that passed since last time,
## on every gatherable that is still standing. Override to grow something back.
func regrow(_days: float) -> void:
	pass

## If true, finishing a gather switches this node to a depleted state in place via harvest() instead of removing it.
func regrows_in_place() -> bool:
	return false

## Called when a regrows_in_place() gatherable finishes being harvested.
func harvest() -> void:
	pass
