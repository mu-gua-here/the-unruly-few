class_name ZoneOutlines
extends Node3D
## Draws every zone as an outline around its tiles instead of painted tiles: the zone's colour with a black edge on both sides,
## laid on the terrain along the zone's bounds. A zone that is being edited (set_editing) gets marching dashes instead of a
## solid line. Rebuilds only the zones whose tiles or looks changed, once per frame at most; nothing is evaluated per tile per frame.

const OUTLINE_SHADER := preload("res://shaders/zone_outline.gdshader")

## Full width of the line in world units (the coloured part plus the two black edges)
@export var line_width := 0.24
## How far above the ground the line floats, so it never sinks into the terrain
@export var lift := 0.08

const GROUND_RETRIES := 6 # the ground collision may not answer yet at start: look again this many times
const GROUND_RETRY_INTERVAL := 1.0

var _builder: Builder
var _zones: ZoneMap
var _grid: GridMap # the grid the zone cells are in (the Zones overlay, which no longer draws anything itself)
var _meshes: Dictionary = {} # zone type -> MeshInstance3D
var _materials: Dictionary = {} # zone type -> ShaderMaterial
var _editing: Dictionary = {} # zone type -> true while it is being edited
var _dirty: Dictionary = {} # zone types to rebuild next frame
var _ground_missing := false # a rebuild could not read the ground height somewhere
var _retries_left := GROUND_RETRIES
var _retry_timer := 0.0


func setup(builder: Builder, zones: ZoneMap, grid: GridMap) -> void:
	_builder = builder
	_zones = zones
	_grid = grid
	top_level = true # the outline is in world space whatever its parent is doing
	global_transform = Transform3D.IDENTITY
	_zones.cell_changed.connect(_on_cell_changed)
	_zones.defs_changed.connect(_on_defs_changed)
	for type in ZoneMap.zone_types():
		_dirty[type] = true


## While true the zone's outline is drawn as marching dashes (it is being edited); false = solid again
func set_editing(type: int, on: bool) -> void:
	if on:
		_editing[type] = true
	else:
		_editing.erase(type)
	if _materials.has(type):
		_materials[type].set_shader_parameter("animate", 1.0 if on else 0.0)


func _on_cell_changed(_cell: Vector3i, old_type: int, new_type: int) -> void:
	if old_type != ZoneMap.Type.NONE:
		_dirty[old_type] = true
	if new_type != ZoneMap.Type.NONE:
		_dirty[new_type] = true


# A zone was added, removed or recoloured: look at all of them again
func _on_defs_changed() -> void:
	for type in _meshes.keys():
		_dirty[type] = true
	for type in ZoneMap.zone_types():
		_dirty[type] = true


func _process(delta: float) -> void:
	if not _dirty.is_empty():
		var types := _dirty.keys()
		_dirty.clear()
		for type in types:
			_rebuild(type)
	elif _ground_missing and _retries_left > 0:
		_retry_timer += delta
		if _retry_timer >= GROUND_RETRY_INTERVAL:
			_retry_timer = 0.0
			_retries_left -= 1
			_ground_missing = false
			for type in _meshes.keys():
				_dirty[type] = true


func _rebuild(type: int) -> void:
	if not ZoneMap.INFO.has(type) or type == ZoneMap.Type.NONE or _zones.cells_of(type).is_empty():
		_remove(type)
		return

	# The tiles as columns, and the directed edges that face empty space, going clockwise around the zone
	var columns := {}
	var ref_y := 0
	for cell in _zones.cells_of(type):
		columns[Vector2i(cell.x, cell.z)] = true
		ref_y = cell.y
	var next := {} # corner -> corners an outline edge goes to from there
	for key in columns:
		var x: int = key.x
		var z: int = key.y
		if not columns.has(Vector2i(x, z - 1)):
			_add_edge(next, Vector2i(x, z), Vector2i(x + 1, z))
		if not columns.has(Vector2i(x + 1, z)):
			_add_edge(next, Vector2i(x + 1, z), Vector2i(x + 1, z + 1))
		if not columns.has(Vector2i(x, z + 1)):
			_add_edge(next, Vector2i(x + 1, z + 1), Vector2i(x, z + 1))
		if not columns.has(Vector2i(x - 1, z)):
			_add_edge(next, Vector2i(x, z + 1), Vector2i(x, z))

	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	while not next.is_empty():
		var loop := _take_loop(next)
		if loop.size() >= 3:
			_append_ribbon(loop, ref_y, verts, uvs, indices)

	if verts.is_empty():
		_remove(type)
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var instance: MeshInstance3D = _meshes.get(type)
	if instance == null:
		instance = MeshInstance3D.new()
		instance.name = "Outline_%d" % type
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.material_override = _material_for(type)
		add_child(instance)
		_meshes[type] = instance
	instance.mesh = mesh
	var material: ShaderMaterial = _material_for(type)
	material.set_shader_parameter("line_color", ZoneMap.color(type))
	material.set_shader_parameter("animate", 1.0 if _editing.has(type) else 0.0)


func _remove(type: int) -> void:
	if _meshes.has(type):
		_meshes[type].queue_free()
		_meshes.erase(type)
	_materials.erase(type)


func _material_for(type: int) -> ShaderMaterial:
	if not _materials.has(type):
		var material := ShaderMaterial.new()
		material.shader = OUTLINE_SHADER
		_materials[type] = material
	return _materials[type]


func _add_edge(next: Dictionary, from: Vector2i, to: Vector2i) -> void:
	if not next.has(from):
		next[from] = []
	next[from].append(to)


# Follows edges from some corner until it comes back to where it started. Uses the edges up.
func _take_loop(next: Dictionary) -> Array[Vector2i]:
	var start: Vector2i = next.keys()[0]
	var loop: Array[Vector2i] = [start]
	var current := start
	while true:
		var options: Array = next.get(current, [])
		if options.is_empty():
			break
		var to: Vector2i = options.pop_back()
		if options.is_empty():
			next.erase(current)
		if to == start:
			break
		loop.append(to)
		current = to
	return loop


# World position of a grid corner, lying on the ground
func _corner_to_world(corner: Vector2i, ref_y: int) -> Vector3:
	var cs := _grid.cell_size
	var origin_offset := Vector3(cs.x * 0.5 if _grid.cell_center_x else 0.0, 0.0, cs.z * 0.5 if _grid.cell_center_z else 0.0)
	var world_pos := _grid.to_global(_grid.map_to_local(Vector3i(corner.x, ref_y, corner.y)) - origin_offset)
	var ground_y := _builder.ground_height_at(world_pos)
	if is_nan(ground_y):
		_ground_missing = true
	else:
		world_pos.y = ground_y
	world_pos.y += lift
	return world_pos


# A closed strip along the loop, mitred at the corners. UV.x = distance along it, UV.y = across it.
func _append_ribbon(loop: Array[Vector2i], ref_y: int, verts: PackedVector3Array, uvs: PackedVector2Array, indices: PackedInt32Array) -> void:
	var points: Array[Vector3] = []
	for corner in loop:
		points.append(_corner_to_world(corner, ref_y))
	var count := points.size()
	var half := line_width * 0.5
	var base := verts.size()
	var along := 0.0
	for i in count + 1:
		var idx := i % count
		var prev := points[(idx - 1 + count) % count]
		var here := points[idx]
		var after := points[(idx + 1) % count]
		var d1 := Vector3(here.x - prev.x, 0.0, here.z - prev.z).normalized()
		var d2 := Vector3(after.x - here.x, 0.0, after.z - here.z).normalized()
		var n1 := Vector3(d1.z, 0.0, -d1.x)
		var n2 := Vector3(d2.z, 0.0, -d2.x)
		var mitre := (n1 + n2).normalized()
		var offset := mitre * (half / maxf(mitre.dot(n1), 0.5))
		if i > 0:
			var before := points[(idx - 1 + count) % count]
			along += Vector2(here.x - before.x, here.z - before.z).length()
		verts.append(here + offset)
		uvs.append(Vector2(along, 0.0))
		verts.append(here - offset)
		uvs.append(Vector2(along, 1.0))
	for i in count:
		var a := base + i * 2
		indices.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
