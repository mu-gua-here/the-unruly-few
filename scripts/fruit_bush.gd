extends Gatherable
class_name FruitBush

## A bush with fruit hanging on it. Fruit is picked one at a time (E for the player, one per gather cycle for citizens)
## without any progress bar, and the bush stays standing, bare, once the last one is gone. The player can still chop it
## down like a tree (hold click): the fruit still hanging drops, and depleted_scene (trampled bush) is left behind.
## Needs Structure.secondary_resource_type = the fruit's resource ("food").

## A Node3D whose children are the fruit meshes hanging on the bush (the "Fruit" node). The bush's fruit count is the
## number of children.
@export var fruit_container: Node3D
## A bush that is still standing grows its fruit back: a bush stripped bare is full again after this many in-game days,
## one fruit at a time (so the gap between fruits is this divided by the number of fruit on it). A bush that gets
## chopped down does not come back.
@export var fruit_regrow_days := 3.0
var _fruit_regrow_clock := 0.0 # in-game days of growth stored toward the next fruit

func _ready() -> void:
	super._ready()
	add_to_group("fruit_bush")

# --- Gatherable hooks ------------------------------------------------------------------------------------------------

func is_pick_only() -> bool:
	return true

## A bush with nothing left to pick (it stays in the world, just bare)
func is_depleted() -> bool:
	return fruits_left() <= 0

## Chop progress 0..1 -> fruits still hanging: the first ones go as soon as the chopping starts (same rule as the
## dropped props, see take_hanging_drops), so every peer shows the same bush.
func on_gather_progress(progress: float) -> void:
	var total := get_fruit_count()
	var gone := floori(progress * total)
	for i in range(mini(gone, total)):
		(fruit_container.get_child(i) as Node3D).visible = false # (never shows one again: some may already be picked)

func has_hanging_drops() -> bool:
	return get_fruit_count() > 0

func take_hanging_drops(prev: float, new: float) -> Array[Vector3]:
	var spots: Array[Vector3] = []
	var total := get_fruit_count()
	for i in range(floori(prev * total), floori(new * total)):
		if is_fruit_picked(i):
			continue # already picked by hand
		spots.append(get_fruit_position(i))
	return spots

func regrow(days: float) -> void:
	regrow_fruit(days)

# --- Fruit ---------------------------------------------------------------------------------------------------------

## How many fruits hang on this bush when untouched
func get_fruit_count() -> int:
	return fruit_container.get_child_count() if fruit_container != null else 0

## Where the index-th fruit hangs, in world space
func get_fruit_position(index: int) -> Vector3:
	if fruit_container != null and index < fruit_container.get_child_count():
		var fruit := fruit_container.get_child(index) as Node3D
		if fruit != null:
			return fruit.global_position
	return global_position

## Fruits still hanging that nobody has picked
func fruits_left() -> int:
	if fruit_container == null:
		return 0
	var count := 0
	for fruit in fruit_container.get_children():
		if (fruit as Node3D).visible:
			count += 1
	return count

## Loading a save: hides fruit until only `left` hang here. The hidden ones count as picked, so chopping the bush later
## doesn't drop them a second time (they already exist as props, or were eaten).
func set_fruits_left(left: int) -> void:
	if fruit_container == null:
		return
	var to_remove := fruits_left() - left
	for fruit in fruit_container.get_children():
		if to_remove <= 0:
			break
		var node := fruit as Node3D
		if node.visible:
			node.visible = false
			node.set_meta("picked", true)
			to_remove -= 1

## Takes one hanging fruit off (hides it) and returns where it hung, or Vector3.INF if there is none
func take_fruit() -> Vector3:
	if fruit_container == null:
		return Vector3.INF
	for fruit in fruit_container.get_children():
		var node := fruit as Node3D
		if node.visible:
			node.visible = false
			node.set_meta("picked", true)
			return node.global_position
	return Vector3.INF

## Whether the index-th fruit was already picked by hand (so chopping the bush doesn't drop it a second time)
func is_fruit_picked(index: int) -> bool:
	if fruit_container == null or index >= fruit_container.get_child_count():
		return false
	return fruit_container.get_child(index).get_meta("picked", false)

## Lets `days` in-game days of growth pass: brings back at most one fruit per share of fruit_regrow_days, one after another,
## never all at once. Returns how many came back. A full bush stores no growth.
func regrow_fruit(days: float) -> int:
	if fruit_container == null or fruit_regrow_days <= 0.0:
		return 0
	var total := get_fruit_count()
	var missing := total - fruits_left()
	if missing <= 0:
		_fruit_regrow_clock = 0.0
		return 0
	_fruit_regrow_clock += days
	var gap := fruit_regrow_days / float(total)
	var grown := 0
	while _fruit_regrow_clock >= gap and missing > 0:
		_fruit_regrow_clock -= gap
		missing -= 1
		grown += 1
		_show_one_fruit()
	return grown

# Puts the first fruit that is not hanging back on the bush (and forgets it was picked, so it can be picked again)
func _show_one_fruit() -> void:
	for fruit in fruit_container.get_children():
		var node := fruit as Node3D
		if node != null and not node.visible:
			node.visible = true
			node.set_meta("picked", false)
			return
