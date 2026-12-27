extends Node3D
class_name StructureFire

@export var light: OmniLight3D
@export var flame: GPUParticles3D
@export var smoke: GPUParticles3D
@export var embers: GPUParticles3D
@export var damage: FireDamage
@export var base_energy := 2.25
@export_range(0.0, 1.0) var flicker := 0.3

var _time := randf() * 10.0
## Buckets of water still needed to put this out (see Builder.douse_target)
var splashes_left := 1


## One bucket landed but the fire is still going: it shrinks
func douse() -> void:
	splashes_left -= 1
	base_energy *= 0.7
	if flame != null:
		flame.amount_ratio *= 0.65


func _ready() -> void:
	if flame != null:
		flame.emitting = true
	if smoke != null:
		smoke.emitting = true
	if embers != null:
		embers.emitting = true


func setup(kind: String) -> void:
	match kind:
		"structure", "site":
			splashes_left = 3
			_configure_box(flame, Vector3(0, 2.2, 0), Vector3(2.2, 1.5, 2.2), 48, 1.4, 2.5, 1.8, 3.4)
			_configure_box(smoke, Vector3(0, 4.0, 0), Vector3(1.9, 0.7, 1.9), 18, 1.6, 2.8, 1.6, 2.8)
			_configure_box(embers, Vector3(0, 2.8, 0), Vector3(2.2, 1.6, 2.2), 16, 1.0, 1.5, 2.0, 3.6)
			if light != null:
				light.position = Vector3(0, 3.8, 0)
				base_energy = 3.5
				light.omni_range = 18.0
			if damage != null:
				damage.radius = 4.5
				damage.entity_dps = 8.0
				damage.ignite_seconds = 3.0
		"tree":
			_configure_sphere(flame, Vector3(0, 2.3, 0), 1.35, 32, 1.1, 1.8, 1.4, 2.8)
			_configure_sphere(smoke, Vector3(0, 4.5, 0), 1.1, 12, 1.3, 2.4, 1.4, 2.5)
			_configure_sphere(embers, Vector3(0, 2.8, 0), 1.4, 12, 0.9, 1.3, 1.8, 3.2)
			if light != null:
				light.position = Vector3(0, 3.2, 0)
				base_energy = 2.5
				light.omni_range = 15.0
			if damage != null:
				damage.radius = 3.0
				damage.entity_dps = 6.0
				damage.ignite_seconds = 2.5
		"bush":
			_configure_sphere(flame, Vector3(0, 0.85, 0), 0.95, 22, 0.75, 1.25, 1.0, 2.0)
			_configure_sphere(smoke, Vector3(0, 1.8, 0), 0.8, 8, 0.9, 1.6, 1.1, 2.0)
			_configure_sphere(embers, Vector3(0, 1.1, 0), 1.0, 8, 0.8, 1.1, 1.5, 2.6)
			if light != null:
				light.position = Vector3(0, 1.5, 0)
				base_energy = 1.75
				light.omni_range = 12.0
			if damage != null:
				damage.radius = 2.0
				damage.entity_dps = 5.0
				damage.ignite_seconds = 2.0


func _configure_box(p: GPUParticles3D, pos: Vector3, extents: Vector3, amount: int, s_min: float, s_max: float, v_min: float, v_max: float) -> void:
	if p == null:
		return
	p.position = pos
	p.amount = amount
	var mat := p.process_material as ParticleProcessMaterial
	if mat != null:
		mat = mat.duplicate() as ParticleProcessMaterial
		mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		mat.emission_box_extents = extents
		mat.scale_min = s_min
		mat.scale_max = s_max
		mat.initial_velocity_min = v_min
		mat.initial_velocity_max = v_max
		p.process_material = mat


func _configure_sphere(p: GPUParticles3D, pos: Vector3, radius: float, amount: int, s_min: float, s_max: float, v_min: float, v_max: float) -> void:
	if p == null:
		return
	p.position = pos
	p.amount = amount
	var mat := p.process_material as ParticleProcessMaterial
	if mat != null:
		mat = mat.duplicate() as ParticleProcessMaterial
		mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		mat.emission_sphere_radius = radius
		mat.scale_min = s_min
		mat.scale_max = s_max
		mat.initial_velocity_min = v_min
		mat.initial_velocity_max = v_max
		p.process_material = mat


func _process(delta: float) -> void:
	if light == null:
		return
	_time += delta
	var shake := 0.5 * sin(_time * 12.0) + 0.5 * sin(_time * 6.3 + 1.9)
	light.light_energy = base_energy * (1.0 + flicker * shake * 0.5)
