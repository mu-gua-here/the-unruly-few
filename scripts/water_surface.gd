@tool
extends Node3D
class_name WaterSurface

## Flat ocean surface: renders a single camera-following quad sized past camera.far
## and answers height_at(x, z) with sea_level.

const SHADER_PATH := "res://shaders/water_surface.gdshader"
const MESH_NODE_NAME := "WaterQuadMesh"

@export var sea_level := 0.0
@export var follow_target: Node3D
@export var min_extent := 2000.0:
	set(v):
		min_extent = maxf(v, 10.0)
		_dirty = true
@export var far_multiplier := 2.5:
	set(v):
		far_multiplier = maxf(v, 1.0)
		_dirty = true
@export var material: ShaderMaterial:
	set(v):
		material = v
		_dirty = true

var _dirty := true
var _mesh_instance: MeshInstance3D
var _default_material: ShaderMaterial
var _active_material: ShaderMaterial
var _current_extent := 0.0


func _ready() -> void:
	process_priority = 100


func _exit_tree() -> void:
	if _mesh_instance != null and is_instance_valid(_mesh_instance):
		_mesh_instance.queue_free()
	_mesh_instance = null
	_dirty = true


func _process(_delta: float) -> void:
	if _dirty:
		_setup()
	_update_transform_and_extent()


func height_at(_x: float, _z: float) -> float:
	return sea_level


func max_amplitude() -> float:
	return 0.0


func _setup() -> void:
	_dirty = false

	if material != null:
		_active_material = material
	else:
		if _default_material == null:
			_default_material = ShaderMaterial.new()
			_default_material.shader = load(SHADER_PATH)
		_active_material = _default_material

	if _mesh_instance == null or not is_instance_valid(_mesh_instance):
		for stale_name in [MESH_NODE_NAME, "WaterGridMesh"]:
			var existing := get_node_or_null(stale_name)
			if existing != null:
				existing.free()
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = MESH_NODE_NAME
		_mesh_instance.top_level = true
		_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mesh_instance, false, Node.INTERNAL_MODE_FRONT)

	var quad := PlaneMesh.new()
	quad.subdivide_width = 0
	quad.subdivide_depth = 0
	_mesh_instance.mesh = quad
	_mesh_instance.material_override = _active_material
	_mesh_instance.extra_cull_margin = 1.0
	_current_extent = 0.0
	_apply_extent(_desired_extent())


func _desired_extent() -> float:
	var cam := _active_camera()
	var cam_far := cam.far if cam != null else 4000.0
	return maxf(min_extent, cam_far * far_multiplier)


func _apply_extent(extent: float) -> void:
	if _mesh_instance == null or not (_mesh_instance.mesh is PlaneMesh):
		return
	if absf(_current_extent - extent) <= 1.0:
		return
	_current_extent = extent
	(_mesh_instance.mesh as PlaneMesh).size = Vector2(extent, extent)
	var fade_end := maxf(extent * 0.5 - 8.0, 1.0)
	_active_material.set_shader_parameter("fade_end", fade_end)
	_active_material.set_shader_parameter("fade_start", maxf(fade_end * 0.6, 0.5))


func _active_camera() -> Camera3D:
	if Engine.is_editor_hint():
		var editor_interface = Engine.get_singleton("EditorInterface")
		if editor_interface == null:
			return null
		var vp = editor_interface.get_editor_viewport_3d(0)
		return vp.get_camera_3d() if vp != null else null
	return get_viewport().get_camera_3d()


func _update_transform_and_extent() -> void:
	if _mesh_instance == null or not is_instance_valid(_mesh_instance):
		return
	_apply_extent(_desired_extent())
	var anchor: Node3D = follow_target if follow_target != null else _active_camera()
	if anchor == null:
		return
	var p := anchor.global_position
	_mesh_instance.global_position = Vector3(p.x, sea_level, p.z)
