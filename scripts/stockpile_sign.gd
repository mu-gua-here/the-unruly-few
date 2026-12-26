extends Node3D
class_name StockpileSign

## A wooden board standing at the edge of its stockpile zone, showing the live count (both faces) and bouncing whenever a
## resource is added to the pile. Like Bonfire, it follows its zone (ZoneMap): hidden (with collision/avoidance off) while
## no tiles of that zone exist, and placed at the zone's edge once tiles are zoned.

@export var front_count: Label3D
## Optional: a sign with only a front face leaves this empty
@export var back_count: Label3D
## Zone this sign belongs to. If left as NONE, it is inferred from Builder's stockpile sign exports.
@export var zone_type: ZoneMap.Type = ZoneMap.Type.NONE
## Distance (metres) outside the zone's edge where the sign stands.
@export var edge_margin := 1.0

var _bounce_tween: Tween
var _counts_text := ""
var _builder: Builder
var _dirty := true
var _resolved_zone: int = ZoneMap.Type.NONE
var _bodies: Array[Dictionary] = [] # [{node: CollisionObject3D, layer: int, mask: int}]
var _obstacles: Array[NavigationObstacle3D] = []


func _ready() -> void:
	_cache_physics_children(self)
	_set_active(false)


func _cache_physics_children(node: Node) -> void:
	for child in node.get_children():
		if child is StaticBody3D:
			var body := child as StaticBody3D
			_bodies.append({"node": body, "layer": body.collision_layer, "mask": body.collision_mask})
		elif child is NavigationObstacle3D:
			_obstacles.append(child as NavigationObstacle3D)
		_cache_physics_children(child)


func _process(_delta: float) -> void:
	if _builder == null:
		_builder = Globals.builder as Builder
		if _builder == null or _builder.zones == null:
			_builder = null
			return
		_resolved_zone = _resolve_zone_type()
		_builder.zones.cell_changed.connect(_on_zone_cell_changed)
		_dirty = true
	if _dirty:
		_dirty = false
		_place_at_zone()


func _resolve_zone_type() -> int:
	if zone_type != ZoneMap.Type.NONE:
		return zone_type
	if _builder != null:
		if _builder.food_stockpile_sign == self:
			return ZoneMap.Type.FOOD_STOCKPILE
		if _builder.hay_stockpile_sign == self:
			return ZoneMap.Type.HAY_STOCKPILE
		if _builder.stockpile_sign == self:
			return ZoneMap.Type.LOG_STOCKPILE
	return ZoneMap.Type.NONE


func _on_zone_cell_changed(_cell: Vector3i, old_type: int, new_type: int) -> void:
	if _resolved_zone == ZoneMap.Type.NONE:
		return
	if old_type == _resolved_zone or new_type == _resolved_zone:
		_dirty = true


## Moves the sign just outside the edge of its zone, facing along its authored orientation.
## Hidden while no tiles of that zone exist.
func _place_at_zone() -> void:
	if _resolved_zone == ZoneMap.Type.NONE or _builder == null:
		_set_active(false)
		return
	var cells := _builder.zones.cells_of(_resolved_zone)
	if cells.is_empty():
		_set_active(false)
		return
	var grid: GridMap = _builder.zone_overlay if _builder.zone_overlay != null else _builder.world
	var cs := grid.cell_size
	var to_centre := Vector3(0.0 if grid.cell_center_x else cs.x * 0.5, 0.0, 0.0 if grid.cell_center_z else cs.z * 0.5)
	var half_x := cs.x * 0.5
	var half_z := cs.z * 0.5
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for cell in cells:
		var p := grid.to_global(grid.map_to_local(cell) + to_centre)
		min_x = minf(min_x, p.x - half_x)
		max_x = maxf(max_x, p.x + half_x)
		min_z = minf(min_z, p.z - half_z)
		max_z = maxf(max_z, p.z + half_z)
	var target := Vector3((min_x + max_x) * 0.5, global_position.y, (min_z + max_z) * 0.5)
	# Stand just outside the edge opposite the direction the front face points (so the sign looks across the zone).
	var front := global_transform.basis.z
	front.y = 0.0
	if absf(front.z) >= absf(front.x):
		target.z = (min_z - edge_margin) if front.z >= 0.0 else (max_z + edge_margin)
	else:
		target.x = (min_x - edge_margin) if front.x >= 0.0 else (max_x + edge_margin)
	var ground_y := _builder.terrain_height_at(target) # terrain only, or the ray would land on the sign itself
	if is_nan(ground_y):
		_dirty = true # ground collision may not be registered yet on frame 1
		return
	target.y = ground_y
	_set_active(true)
	global_position = target


func _set_active(on: bool) -> void:
	visible = on
	for entry in _bodies:
		var body := entry["node"] as StaticBody3D
		if is_instance_valid(body):
			body.process_mode = Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
			body.collision_layer = int(entry["layer"]) if on else 0
			body.collision_mask = int(entry["mask"]) if on else 0
	for obstacle in _obstacles:
		if is_instance_valid(obstacle):
			obstacle.avoidance_enabled = on


func set_counts(text: String) -> void:
	if text == _counts_text:
		return
	_counts_text = text
	front_count.text = text
	if back_count != null:
		back_count.text = text


func bounce() -> void:
	if _bounce_tween != null:
		_bounce_tween.kill()
	scale = Vector3.ONE
	_bounce_tween = create_tween()
	_bounce_tween.tween_property(self, "scale", Vector3.ONE * 1.12, 0.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_bounce_tween.tween_property(self, "scale", Vector3.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
