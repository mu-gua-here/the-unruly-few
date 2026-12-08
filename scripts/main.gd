extends Node3D

@export var COMPAT_ENVIRONMENT: Environment
@export var NATIVE_ENVIRONMENT: Environment

@export var world_environment_node: WorldEnvironment

# Underwater look = a camera-attached overlay (View/Camera/UnderwaterOverlay, shaders/underwater.gdshader).
# It is NOT environment fog, so the water surface's own shallow/deep colours are left alone.
# main.gd only toggles it and tells it how bright the day is.
@export_category("Underwater")
@export_range(0.0, 1.0) var underwater_ambient_multiplier: float = 0.0  # darkens ambient relative to the surface's current level, not an absolute value
@export var underwater_day_luminance: float = 0.75  # surface fog luminance that counts as "full daylight" for the overlay
@export_range(0.0, 1.0) var underwater_min_light: float = 0.08  # overlay never goes darker than this (night)

@onready var day_night_cycle: Node = get_node_or_null("DayNightCycle")
@onready var view: Node3D = get_node_or_null("View")

@onready var _underwater_overlay := get_node_or_null("View/Camera/UnderwaterOverlay") as MeshInstance3D

var _camera_water_level := 0.0 # surface height above the camera, set by _query_camera_in_fluid()
var _baseline_ambient_energy: float

func _enter_tree() -> void:
	if world_environment_node == null:
		world_environment_node = get_node_or_null("WorldEnvironment") as WorldEnvironment
	# Select the renderer-specific resource before child nodes such as DayNightCycle initialize.
	_swap_environment_for_renderer()

func _ready():
	# Run after DayNightCycle (default process_priority 0) so whenever we
	# read the environment's "current" values this frame, they're already
	# this frame's fresh day/night numbers, not last frame's.
	process_priority = 10
	if world_environment_node and world_environment_node.environment:
		var env := world_environment_node.environment
		_baseline_ambient_energy = env.ambient_light_energy

func _process(_delta: float) -> void:
	if world_environment_node == null or world_environment_node.environment == null:
		return
	var camera := view.get_node_or_null("Camera") if view else null
	if camera == null:
		return
	var env := world_environment_node.environment

	var camera_in_fluid := _query_camera_in_fluid(camera)

	if not camera_in_fluid:
		# Track the surface's ambient while surfaced so the underwater darkening
		# always scales from the current time of day.
		_baseline_ambient_energy = env.ambient_light_energy
		if _underwater_overlay:
			_underwater_overlay.visible = false
		return
	
	env.ambient_light_energy = _baseline_ambient_energy * underwater_ambient_multiplier
	if _underwater_overlay:
		_underwater_overlay.visible = true
		# Env fog is no longer overwritten while submerged, so it still holds the
		# day/night colour -- use it as the "how bright is it up there" signal.
		var light := clampf(env.fog_light_color.get_luminance() / underwater_day_luminance, underwater_min_light, 1.0)
		var mat := _underwater_overlay.material_override as ShaderMaterial
		if mat:
			mat.set_shader_parameter("light_level", light)
			# Surface right above the camera, ocean waves or river, whichever FluidArea3D reports,
			# so only the below-water part of each view ray gets tinted.
			mat.set_shader_parameter("water_level", _camera_water_level)

func _swap_environment_for_renderer() -> void:
	# Compatibility ("gl_compatibility") and Forward+ ("forward_plus") render
	# fog/lighting/glow differently enough that one Environment resource
	# use different environment files for each
	if world_environment_node == null:
		push_error("main.gd: WorldEnvironment node not found.")
		return
	if COMPAT_ENVIRONMENT == null or NATIVE_ENVIRONMENT == null:
		push_error("main.gd: COMPAT_ENVIRONMENT or NATIVE_ENVIRONMENT not set.")
		return
	var environment := COMPAT_ENVIRONMENT if RenderingServer.get_current_rendering_method() == "gl_compatibility" else NATIVE_ENVIRONMENT 
	if environment == null:
		push_error("main.gd: failed to load renderer-specific environment.")
		return

	world_environment_node.environment = environment

func _query_camera_in_fluid(camera: Camera3D) -> bool:
	var space_state := get_world_3d().direct_space_state
	var params := PhysicsPointQueryParameters3D.new()
	params.position = camera.global_position
	params.collide_with_areas = true
	params.collide_with_bodies = false
	var hits := space_state.intersect_point(params, 4)
	for hit in hits:
		var collider = hit.get("collider")
		if collider is FluidArea3D:
			# The Area3D shape is only a coarse trigger volume (much taller than the real
			# water -- see FluidArea3D's own class comment), so being inside IT isn't the
			# same as being underwater
			var surface: float = collider.get_surface_height(camera.global_position)
			if camera.global_position.y <= surface:
				_camera_water_level = surface
				return true
	return false
