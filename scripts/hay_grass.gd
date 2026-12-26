@tool
extends Gatherable
class_name HayGrass

## A patch of tall wild grass made of 3D triangular pyramids that yields hay when cut,
## switches to short stubble instead of disappearing, and regrows through discrete stages
## so TreeMultiMeshBatch updates instances cleanly via visibility_changed.

@export var full_visual: MeshInstance3D
@export var half_visual: MeshInstance3D
@export var stubble_visual: MeshInstance3D
@export var hay_regrow_days := 1.5

static var _mesh_full: ArrayMesh
static var _mesh_half: ArrayMesh
static var _mesh_stubble: ArrayMesh

var _depleted := false
var _stage := 2 # 2 = full, 1 = half, 0 = stubble
var _regrow_clock := 0.0

func _enter_tree() -> void:
	if Engine.is_editor_hint():
		set_process(true)


func _ready() -> void:
	_ensure_meshes()
	_apply_stage(2)
	if Engine.is_editor_hint():
		set_process(true)
		return
	super._ready()
	add_to_group("hay_grass")


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		_ensure_meshes()
		return
	super._process(delta)

func is_depleted() -> bool:
	return _depleted

func regrows_in_place() -> bool:
	return true

func harvests_on_click() -> bool:
	return true

func on_gather_progress(progress: float) -> void:
	if _depleted:
		return
	var target_stage := 1 if progress >= 0.5 else 2
	if target_stage != _stage:
		_apply_stage(target_stage)

func harvest() -> void:
	_depleted = true
	_regrow_clock = 0.0
	_apply_stage(0)

func regrow(days: float) -> void:
	if not _depleted or hay_regrow_days <= 0.0:
		return
	_regrow_clock += days
	if _regrow_clock >= hay_regrow_days:
		_depleted = false
		_regrow_clock = 0.0
		_apply_stage(2)
	elif _regrow_clock >= hay_regrow_days * 0.5 and _stage == 0:
		_apply_stage(1)

func get_stage() -> int:
	return _stage

func set_stage(stage: int) -> void:
	stage = clampi(stage, 0, 2)
	_depleted = stage < 2
	_regrow_clock = hay_regrow_days * 0.5 if stage == 1 else 0.0
	_apply_stage(stage)

func _apply_stage(stage: int) -> void:
	_stage = stage
	if full_visual != null:
		full_visual.visible = stage == 2
	if half_visual != null:
		half_visual.visible = stage == 1
	if stubble_visual != null:
		stubble_visual.visible = stage == 0

func _ensure_meshes() -> void:
	if _mesh_full == null:
		_mesh_full = _build_tuft_mesh([
			{"pos": Vector3(-0.18, 0.0, 0.10), "yaw": 0.25, "tilt": 0.22, "w": 0.24, "h": 1.12},
			{"pos": Vector3(0.20, 0.0, -0.08), "yaw": 1.35, "tilt": 0.24, "w": 0.24, "h": 1.15},
			{"pos": Vector3(0.04, 0.0, 0.20), "yaw": 2.40, "tilt": 0.28, "w": 0.22, "h": 0.95},
			{"pos": Vector3(-0.08, 0.0, -0.20), "yaw": 3.55, "tilt": 0.20, "w": 0.22, "h": 0.98},
			{"pos": Vector3(0.0, 0.0, 0.0), "yaw": 4.70, "tilt": 0.14, "w": 0.26, "h": 1.22},
			{"pos": Vector3(-0.24, 0.0, -0.06), "yaw": 5.50, "tilt": 0.30, "w": 0.20, "h": 0.88},
		], Color(0.86, 0.72, 0.28, 1.0), 0.16)
	if _mesh_half == null:
		_mesh_half = _build_tuft_mesh([
			{"pos": Vector3(-0.16, 0.0, 0.08), "yaw": 0.25, "tilt": 0.18, "w": 0.22, "h": 0.56},
			{"pos": Vector3(0.18, 0.0, -0.06), "yaw": 1.40, "tilt": 0.20, "w": 0.22, "h": 0.58},
			{"pos": Vector3(0.02, 0.0, 0.16), "yaw": 2.50, "tilt": 0.22, "w": 0.20, "h": 0.48},
			{"pos": Vector3(-0.06, 0.0, -0.16), "yaw": 3.70, "tilt": 0.16, "w": 0.20, "h": 0.50},
		], Color(0.84, 0.70, 0.28, 1.0), 0.08)
	if _mesh_stubble == null:
		_mesh_stubble = _build_tuft_mesh([
			{"pos": Vector3(-0.14, 0.0, 0.08), "yaw": 0.3, "tilt": 0.12, "w": 0.18, "h": 0.20},
			{"pos": Vector3(0.16, 0.0, -0.06), "yaw": 1.6, "tilt": 0.12, "w": 0.18, "h": 0.20},
			{"pos": Vector3(0.02, 0.0, 0.14), "yaw": 2.9, "tilt": 0.12, "w": 0.18, "h": 0.18},
		], Color(0.68, 0.56, 0.24, 1.0), 0.02)

	if full_visual != null and full_visual.mesh != _mesh_full:
		full_visual.mesh = _mesh_full
	if half_visual != null and half_visual.mesh != _mesh_half:
		half_visual.mesh = _mesh_half
	if stubble_visual != null and stubble_visual.mesh != _mesh_stubble:
		stubble_visual.mesh = _mesh_stubble

static func _build_tuft_mesh(blades: Array[Dictionary], color: Color, sway_strength: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b in blades:
		var pos: Vector3 = b["pos"]
		var _basis := Basis(Vector3.UP, float(b["yaw"])) * Basis(Vector3.RIGHT, float(b["tilt"]))
		var r := float(b["w"]) * 0.55
		var h := float(b["h"])
		var base: Array[Vector3] = []
		for k in 3:
			var angle := float(k) * TAU / 3.0
			base.append(pos + _basis * Vector3(cos(angle) * r, 0.0, sin(angle) * r))
		var tip := pos + _basis * Vector3(0.0, h, 0.0)
		for k in 3:
			var a := base[(k + 1) % 3]
			var c := base[k]
			var normal := (c - a).cross(tip - a).normalized()
			st.set_normal(normal)
			st.set_uv(Vector2(0.0, 1.0))
			st.add_vertex(a)
			st.set_normal(normal)
			st.set_uv(Vector2(0.5, 0.0))
			st.add_vertex(tip)
			st.set_normal(normal)
			st.set_uv(Vector2(1.0, 1.0))
			st.add_vertex(c)

	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/hay_grass.gdshader")
	mat.set_shader_parameter("albedo_color", color)
	mat.set_shader_parameter("sway_strength", sway_strength)
	st.set_material(mat)
	return st.commit()
