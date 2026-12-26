extends Node3D
class_name Bonfire

## The bonfire at the centre of the gathering area. It follows the GATHERING zone (ZoneMap): whenever tiles are zoned or
## cleared it moves to the middle of what is left, and it is hidden (and out of the way) while no gathering zone exists.
## It always burns, brighter and wider as it gets darker (DayNightCycle.sun_height).
## The mesh in bonfire.tscn is a placeholder built from primitives: swap in the Blender model under "Model".

@export var light: OmniLight3D
@export var flame: GPUParticles3D
@export var embers: GPUParticles3D
@export var body: StaticBody3D
@export var obstacle: NavigationObstacle3D

@export var day_energy := 0.8
@export var night_energy := 4.0
@export var day_range := 8.0
@export var night_range := 18.0
@export_range(0.0, 1.0) var flicker := 0.2

var _builder: Builder
var _time := 0.0
var _dirty := true # the gathering zone changed (or was never read yet): re-place the bonfire on the next frame

func _ready() -> void:
	add_to_group("bonfire")

func _process(delta: float) -> void:
	if _builder == null:
		_builder = Globals.builder as Builder
		if _builder == null or _builder.zones == null:
			_builder = null
			return
		_builder.zones.cell_changed.connect(_on_zone_cell_changed)
		_dirty = true
	if _dirty:
		_dirty = false
		_place_in_gathering_zone()
	if visible:
		_update_light(delta)


func _on_zone_cell_changed(_cell: Vector3i, old_type: int, new_type: int) -> void:
	if old_type == ZoneMap.Type.GATHERING or new_type == ZoneMap.Type.GATHERING:
		_dirty = true # (many cells change at once when a zone is painted: placed once, next frame)


## Moves to the middle of the gathering zone, snapped to the zoned tile nearest that middle so it never ends up in a gap.
## Hidden while there is no gathering zone.
func _place_in_gathering_zone() -> void:
	var cells := _builder.zones.cells_of(ZoneMap.Type.GATHERING)
	if cells.is_empty():
		_set_active(false)
		return
	var grid: GridMap = _builder.zone_overlay if _builder.zone_overlay != null else _builder.world
	# Tile centres, using the same convention as ZoneOutlines (map_to_local is the tile centre only when cell_center is on)
	var cs := grid.cell_size
	var to_centre := Vector3(0.0 if grid.cell_center_x else cs.x * 0.5, 0.0, 0.0 if grid.cell_center_z else cs.z * 0.5)
	var positions: Array[Vector3] = []
	var sum := Vector3.ZERO
	var seen := {}
	for cell in cells:
		var column := Vector2i(cell.x, cell.z)
		if seen.has(column):
			continue # (one tile per column, so stacked cells don't pull the middle)
		seen[column] = true
		var p := grid.to_global(grid.map_to_local(cell) + to_centre)
		positions.append(p)
		sum += p
	# The exact middle of the zone (an even-sized zone's middle sits on a tile edge: no snapping to a tile)
	var best := sum / positions.size()
	# Only a zone with a hole or odd shape can have its middle outside itself: then use the nearest tile instead
	if _builder.zone_at(best) != ZoneMap.Type.GATHERING:
		var nearest := positions[0]
		for p in positions:
			if Builder.flat_distance(p, best) < Builder.flat_distance(nearest, best):
				nearest = p
		best = nearest
	var ground_y := _builder.ground_height_at(best)
	if is_nan(ground_y):
		_dirty = true # ground collision may not be registered yet on frame 1
		return
	best.y = ground_y
	_set_active(true)
	global_position = best

func _set_active(on: bool) -> void:
	visible = on
	if flame != null:
		flame.emitting = on
	if embers != null:
		embers.emitting = on
	if body != null:
		body.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
		body.collision_layer = 2 if on else 0
	if obstacle != null:
		obstacle.avoidance_enabled = on


func _update_light(delta: float) -> void:
	if light == null:
		return
	_time += delta
	var cycle := Globals.day_night as DayNightCycle
	var darkness := 1.0
	if cycle != null:
		darkness = clampf(inverse_lerp(0.35, -0.1, cycle.sun_height()), 0.0, 1.0)
	var shake := 0.5 * sin(_time * 11.0) + 0.5 * sin(_time * 5.7 + 2.1)
	light.light_energy = lerpf(day_energy, night_energy, darkness) * (1.0 + flicker * shake * 0.5)
	light.omni_range = lerpf(day_range, night_range, darkness)
