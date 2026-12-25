class_name ZoneOutlines
extends Node3D
## Draws every zone as an inset outline around its tiles plus translucent diagonal stripes inside each tile:
## the zone's colour with a black edge on both sides, laid on the terrain along the zone's bounds.
## Inset outlines never overlap adjacent zones, preventing z-fighting.
## A zone that is being edited (set_editing) gets marching dashes and sliding stripes.
## Rebuilds only the zones whose tiles or looks changed, once per frame at most; nothing is evaluated per tile per frame.

const OUTLINE_SHADER := preload("res://shaders/zone_outline.gdshader")
const FILL_SHADER := preload("res://shaders/zone_fill.gdshader")
const LABEL_FONT := preload("res://fonts/lilita_one_regular.ttf")
const LABEL_RANGE := 26.0
const LABEL_LIFT := 0.85
const LABEL_HIGHLIGHT_LIFT := 1.25

## Full width of the outline in world units (the coloured part plus the two black edges)
@export var line_width := 0.24
## How far inside the tile boundary the outer edge of the outline sits, so adjacent zones never z-fight
@export var edge_inset := 0.01
## How far above the ground the outline floats, so it never sinks into the terrain
@export var lift := 0.08
## How far above the ground the striped tile fill floats (kept below `lift` so the outline sits cleanly on top)
@export var fill_lift := 0.05

const GROUND_RETRIES := 6 # the ground collision may not answer yet at start: look again this many times
const GROUND_RETRY_INTERVAL := 1.0

var _builder: Builder
var _zones: ZoneMap
var _grid: GridMap # the grid the zone cells are in (the Zones overlay, which no longer draws anything itself)
var _meshes: Dictionary = {} # zone type -> MeshInstance3D (outline)
var _materials: Dictionary = {} # zone type -> ShaderMaterial (outline)
var _fill_meshes: Dictionary = {} # zone type -> MeshInstance3D (striped fill)
var _fill_materials: Dictionary = {} # zone type -> ShaderMaterial (striped fill)
var _labels: Dictionary = {} # zone type -> Label3D (world-space affordance label)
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


## While true the zone's outline and stripes animate (it is being edited); false = static again
func set_editing(type: int, on: bool) -> void:
	if on:
		_editing[type] = true
	else:
		_editing.erase(type)
	var anim := 1.0 if on else 0.0
	if _materials.has(type):
		_materials[type].set_shader_parameter("animate", anim)
	if _fill_materials.has(type):
		_fill_materials[type].set_shader_parameter("animate", anim)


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
	_update_zone_labels()


func _relevant_zones() -> Dictionary:
	var out := {}
	if _builder == null:
		return out
	if _builder.zone_edit_type != ZoneMap.Type.NONE:
		out[_builder.zone_edit_type] = true
		return out
	if _builder.build_mode and not _builder.delete_mode:
		out[ZoneMap.Type.BUILD_AREA] = true
		out[ZoneMap.Type.RESTRICTED] = true
		return out
	var player = Globals.player
	if player != null and "_active_held_prop" in player:
		var prop = player._active_held_prop
		if prop != null and is_instance_valid(prop):
			match String(prop.get_meta("resource_type", "")):
				"wood":
					out[ZoneMap.Type.LOG_STOCKPILE] = true
				"food":
					out[ZoneMap.Type.FOOD_STOCKPILE] = true
				"hay":
					out[ZoneMap.Type.HAY_STOCKPILE] = true
	return out


func _update_zone_labels() -> void:
	if _labels.is_empty():
		return
	var player = Globals.player
	var relevant := _relevant_zones()
	var editing := _builder != null and _builder.zone_edit_type != ZoneMap.Type.NONE
	var bob := sin(Time.get_ticks_msec() * 0.003) * 0.06
	for type in _labels:
		var lbl := _labels[type] as Label3D
		if lbl == null:
			continue
		var is_rel := relevant.has(type)
		var base_pos: Vector3 = lbl.get_meta("base_pos", lbl.position)
		var near := false
		if player != null:
			var d := Vector2(player.global_position.x - base_pos.x, player.global_position.z - base_pos.z).length()
			near = d <= LABEL_RANGE
		var _show := near or is_rel or editing
		lbl.visible = _show
		if not _show:
			continue
		var color := ZoneMap.color(type)
		var title := ZoneMap.label(type).to_upper()
		if is_rel and not editing:
			if type == ZoneMap.Type.LOG_STOCKPILE or type == ZoneMap.Type.FOOD_STOCKPILE or type == ZoneMap.Type.HAY_STOCKPILE:
				title += "  ·  Drop here"
			elif type == ZoneMap.Type.RESTRICTED:
				title += "  ·  No building"
		lbl.text = title
		lbl.position.y = base_pos.y + (LABEL_HIGHLIGHT_LIFT + bob if is_rel else LABEL_LIFT)
		lbl.modulate = color.lightened(0.35) if is_rel else Color(color.r, color.g, color.b, 0.72)
		lbl.pixel_size = 0.0075 if is_rel else 0.0055
		# Gently animate matching zone stripes while holding its matching tool
		var anim := 1.0 if (_editing.has(type) or is_rel) else 0.0
		if _materials.has(type):
			_materials[type].set_shader_parameter("animate", anim)
		if _fill_materials.has(type):
			_fill_materials[type].set_shader_parameter("animate", anim)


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

	var corner_cache := {}
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	while not next.is_empty():
		var loop := _take_loop(next)
		if loop.size() >= 3:
			_append_ribbon(loop, ref_y, corner_cache, verts, uvs, indices)

	if verts.is_empty():
		_remove(type)
		return

	var color := ZoneMap.color(type)
	var anim := 1.0 if _editing.has(type) else 0.0

	var instance: MeshInstance3D = _meshes.get(type)
	if instance == null:
		instance = MeshInstance3D.new()
		instance.name = "Outline_%d" % type
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.material_override = _material_for(type)
		add_child(instance)
		_meshes[type] = instance
	instance.mesh = _build_array_mesh(verts, uvs, indices)
	var material := _material_for(type)
	material.set_shader_parameter("line_color", color)
	material.set_shader_parameter("animate", anim)

	# Translucent diagonal stripes inside each tile of the zone
	var fill_verts := PackedVector3Array()
	var fill_uvs := PackedVector2Array()
	var fill_indices := PackedInt32Array()
	var y_delta := fill_lift - lift
	for key in columns:
		var x: int = key.x
		var z: int = key.y
		var base := fill_verts.size()
		for corner in [Vector2i(x, z), Vector2i(x + 1, z), Vector2i(x + 1, z + 1), Vector2i(x, z + 1)]:
			var p := _cached_corner(corner, ref_y, corner_cache) + Vector3(0.0, y_delta, 0.0)
			fill_verts.append(p)
			fill_uvs.append(Vector2(p.x, p.z))
		fill_indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])

	var fill_instance: MeshInstance3D = _fill_meshes.get(type)
	if fill_instance == null:
		fill_instance = MeshInstance3D.new()
		fill_instance.name = "Fill_%d" % type
		fill_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		fill_instance.material_override = _fill_material_for(type)
		add_child(fill_instance)
		_fill_meshes[type] = fill_instance
	fill_instance.mesh = _build_array_mesh(fill_verts, fill_uvs, fill_indices)
	var fill_material := _fill_material_for(type)
	fill_material.set_shader_parameter("fill_color", color)
	fill_material.set_shader_parameter("animate", anim)

	# World-space edge/center label so zones communicate their purpose at a glance
	var sum := Vector3.ZERO
	var count := 0
	for p in fill_verts:
		sum += p
		count += 1
	if count > 0:
		var center := sum / float(count)
		var lbl: Label3D = _labels.get(type)
		if lbl == null:
			lbl = Label3D.new()
			lbl.name = "Label_%d" % type
			lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			lbl.no_depth_test = true
			lbl.font = LABEL_FONT
			lbl.font_size = 44
			lbl.outline_size = 10
			lbl.outline_modulate = Color(0.08, 0.07, 0.06, 0.92)
			lbl.render_priority = 2
			lbl.outline_render_priority = 1
			add_child(lbl)
			_labels[type] = lbl
		lbl.set_meta("base_pos", center)
		lbl.position = center + Vector3(0.0, LABEL_LIFT, 0.0)
		lbl.text = ZoneMap.label(type).to_upper()
		lbl.modulate = Color(color.r, color.g, color.b, 0.72)


func _build_array_mesh(verts: PackedVector3Array, uvs: PackedVector2Array, indices: PackedInt32Array) -> ArrayMesh:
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
	return mesh


func _remove(type: int) -> void:
	if _meshes.has(type):
		_meshes[type].queue_free()
		_meshes.erase(type)
	_materials.erase(type)
	if _fill_meshes.has(type):
		_fill_meshes[type].queue_free()
		_fill_meshes.erase(type)
	_fill_materials.erase(type)
	if _labels.has(type):
		_labels[type].queue_free()
		_labels.erase(type)


func _material_for(type: int) -> ShaderMaterial:
	if not _materials.has(type):
		var material := ShaderMaterial.new()
		material.shader = OUTLINE_SHADER
		_materials[type] = material
	return _materials[type]


func _fill_material_for(type: int) -> ShaderMaterial:
	if not _fill_materials.has(type):
		var material := ShaderMaterial.new()
		material.shader = FILL_SHADER
		_fill_materials[type] = material
	return _fill_materials[type]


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


func _cached_corner(corner: Vector2i, ref_y: int, cache: Dictionary) -> Vector3:
	if not cache.has(corner):
		cache[corner] = _corner_to_world(corner, ref_y)
	return cache[corner]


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


# A closed strip along the loop, inset inside the zone's tiles and mitred at the corners.
# UV.x = distance along it, UV.y = across it (0 = outer edge near tile boundary, 1 = inner edge).
func _append_ribbon(loop: Array[Vector2i], ref_y: int, cache: Dictionary, verts: PackedVector3Array, uvs: PackedVector2Array, indices: PackedInt32Array) -> void:
	var points: Array[Vector3] = []
	for corner in loop:
		points.append(_cached_corner(corner, ref_y, cache))
	var count := points.size()
	var outer_inset := edge_inset
	var inner_inset := edge_inset + line_width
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
		var _scale := 1.0 / maxf(mitre.dot(n1), 0.5)
		if i > 0:
			var before := points[(idx - 1 + count) % count]
			along += Vector2(here.x - before.x, here.z - before.z).length()
		verts.append(here - mitre * (outer_inset * _scale))
		uvs.append(Vector2(along, 0.0))
		verts.append(here - mitre * (inner_inset * _scale))
		uvs.append(Vector2(along, 1.0))
	for i in count:
		var a := base + i * 2
		indices.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
