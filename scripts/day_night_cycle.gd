extends Node3D
class_name DayNightCycle

## Lightweight day/night cycle. Rotates sun/moon lights and lerps WorldEnvironment
## properties without post-process overhead (safe for web export).
## time_of_day: 0.0 = midnight, 0.25 = sunrise, 0.5 = noon, 0.75 = sunset.

const TWILIGHT_HEIGHT := 0.4
const SUN_DISC_BRIGHTNESS := 3.0
const MOON_DISC_BRIGHTNESS := 2.0

@export var enabled := true

@export_group("General")
@export var day_length_seconds: float = 600.0
@export_range(0.0, 1.0) var time_of_day: float = 0.25
@export_range(0.0, 1.0) var start_time: float = 0.25
@export var sun: DirectionalLight3D
@export var world_environment: WorldEnvironment

@export_group("Light")
@export var noon_light_color: Color = Color(1.0, 0.97, 0.9)
@export var noon_light_energy: float = 1.1
@export var horizon_light_color: Color = Color(1.0, 0.55, 0.35)
@export var horizon_light_energy: float = 0.6
@export var night_light_color: Color = Color(0.25, 0.3, 0.45)
@export var night_light_energy: float = 0.05

@export_group("Moon")
## Opposite-side DirectionalLight3D acting as night light and daytime fill. Auto-created if null.
@export var moon: DirectionalLight3D
@export var moon_light_color: Color = Color(0.55, 0.65, 1.0)
@export var moon_light_energy: float = 0.4
@export var moon_day_fill_energy: float = 0.2
@export var moon_shadows := false

@export_group("Ambient")
@export var noon_ambient_color: Color = Color(0.662745, 0.694118, 0.772549)
@export var night_ambient_color: Color = Color(0.16, 0.19, 0.30)
@export var noon_ambient_energy_mult: float = 0.6
@export var night_ambient_energy_mult: float = 0.3
@export var horizon_ambient_energy_bonus: float = 0.5
@export var native_ambient_boost: float = 1.0
@export var compat_ambient_boost: float = 1.8
@export var noon_bg_color: Color = Color(0.560784, 0.592157, 0.670588)
@export var night_bg_color: Color = Color(0.02, 0.02, 0.05)

@export_group("Sky")
## Used only when background_mode is Sky with a ProceduralSkyMaterial.
@export var noon_sky_top_color: Color = Color(0.30, 0.45, 0.75)
@export var night_sky_top_color: Color = Color(0.01, 0.01, 0.04)
@export var noon_sky_horizon_color: Color = Color(0.68, 0.72, 0.78)
@export var night_sky_horizon_color: Color = Color(0.03, 0.03, 0.07)
@export var noon_sky_energy: float = 1.0
@export var night_sky_energy: float = 0.15

@export_group("Fog")
@export var noon_fog_color: Color = Color(0.860812, 0.8745884, 0.897545)
@export var night_fog_color: Color = Color(0.05, 0.06, 0.1)
@export var noon_fog_density: float = 0.8
@export var night_fog_density: float = 0.5
@export var noon_fog_depth_begin: float = 20.0
@export var noon_fog_depth_end: float = 200.0
@export var night_fog_depth_begin: float = 2.0
@export var night_fog_depth_end: float = 45.0
@export var native_fog_distance_mult: float = 1.0
@export var compat_fog_distance_mult: float = 1.0
@export var ocean_material: ShaderMaterial

@export_group("Ultra lighting")
@export var noon_volumetric_density := 0.01
@export var night_volumetric_density := 0.025
@export var noon_volumetric_emission_strength := 0.35
@export var night_volumetric_emission_strength := 0.06

@export_group("Clouds")
@export var cloud_layer: MeshInstance3D
@export var cloud_height := 320.0
@export var cloud_wind := Vector2(6.0, 2.0)
@export_range(0.0, 1.0) var cloud_coverage := 0.5
@export var noon_cloud_color := Color(1.0, 1.0, 1.0)
@export var night_cloud_color := Color(0.1, 0.12, 0.2)
@export var noon_cloud_shade_color := Color(0.62, 0.68, 0.78)
@export var night_cloud_shade_color := Color(0.03, 0.04, 0.08)

# External state controlled by view.gd and pause_menu.gd
var suppress_fog := false
var fancy_lighting := false
var glow_enabled := true
var clouds_enabled := false
var shadows_enabled := true
var fog_distance_scale := 1.0
var fog_min_density := 0.0
var total_days := 0.0

var _cloud_offset := Vector2.ZERO
var _last_sky_day_pct: float = -1.0
var _ambient_env: Environment
var _base_ambient_energy := 1.0
var _sky_update_threshold := 0.01 if OS.has_feature("web") else 0.001
var _fog_mult: float = 1.0
var _ambient_boost: float = 1.0
var _sun_disc: DirectionalLight3D
var _moon_disc: DirectionalLight3D


func _ready() -> void:
	Globals.register_day_night(self)
	if moon == null:
		moon = DirectionalLight3D.new()
		moon.name = "Moon"
		add_child(moon)

	# Sky-only twin lights prevent sky_energy_multiplier from dimming the sun/moon discs at night.
	_sun_disc = _make_sky_disc("SunDisc")
	_moon_disc = _make_sky_disc("MoonDisc")
	if sun:
		sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY

	time_of_day = start_time
	var is_compat := RenderingServer.get_current_rendering_method() == "gl_compatibility"
	_fog_mult = maxf(compat_fog_distance_mult if is_compat else native_fog_distance_mult, 0.01)
	_ambient_boost = compat_ambient_boost if is_compat else native_ambient_boost
	_apply(time_of_day)


func _exit_tree() -> void:
	Globals.clear_day_night(self)


func _process(delta: float) -> void:
	_update_clouds(delta)
	if enabled:
		var step := delta / maxf(day_length_seconds, 1.0)
		time_of_day = fposmod(time_of_day + step, 1.0)
		total_days += step
	_apply(time_of_day)


func sun_height() -> float:
	return sin(time_of_day * TAU - PI / 2.0)


func sky_phase() -> String:
	var h := sun_height()
	if absf(h) < TWILIGHT_HEIGHT:
		return "dawn" if time_of_day < 0.5 else "dusk"
	return "day" if h > 0.0 else "night"


func max_fog_end() -> float:
	return maxf(noon_fog_depth_end, night_fog_depth_end) * fog_distance_scale / _fog_mult


func _make_sky_disc(disc_name: String) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.name = disc_name
	light.sky_mode = DirectionalLight3D.SKY_MODE_SKY_ONLY
	light.shadow_enabled = false
	add_child(light)
	return light


func _apply(t: float) -> void:
	var height := sun_height()
	var day_pct := clampf(height, 0.0, 1.0)
	var horizon_pct := clampf(1.0 - absf(height) * 4.0, 0.0, 1.0)

	if sun:
		sun.rotation.x = t * TAU + PI / 2.0
		sun.light_color = night_light_color.lerp(noon_light_color, day_pct).lerp(horizon_light_color, horizon_pct)
		sun.light_energy = lerpf(lerpf(night_light_energy, noon_light_energy, day_pct), horizon_light_energy, horizon_pct)
		sun.shadow_enabled = shadows_enabled and (day_pct > 0.02 or horizon_pct > 0.3)

		var sky_mult := maxf(lerpf(night_sky_energy, noon_sky_energy, day_pct), 0.01)
		_sun_disc.global_basis = sun.global_basis
		_sun_disc.light_color = sun.light_color
		_sun_disc.light_energy = SUN_DISC_BRIGHTNESS / sky_mult

		if moon and moon.is_inside_tree() and sun.is_inside_tree():
			moon.global_basis = sun.global_basis * Basis(Vector3.UP, PI)
			var night_pct := 1.0 - smoothstep(0.0, 0.35, day_pct)
			moon.light_color = moon_light_color
			moon.light_energy = lerpf(moon_day_fill_energy, moon_light_energy, night_pct)
			moon.shadow_enabled = moon_shadows and night_pct > 0.5
			moon.visible = moon.light_energy > 0.001

			_moon_disc.global_basis = moon.global_basis
			_moon_disc.light_color = moon_light_color
			_moon_disc.light_energy = MOON_DISC_BRIGHTNESS / sky_mult

	if world_environment and world_environment.environment:
		var env := world_environment.environment
		if env != _ambient_env:
			_ambient_env = env
			_base_ambient_energy = env.ambient_light_energy

		env.ambient_light_color = night_ambient_color.lerp(noon_ambient_color, day_pct)
		var ambient_mult := lerpf(night_ambient_energy_mult, noon_ambient_energy_mult, day_pct) + horizon_ambient_energy_bonus * horizon_pct
		env.ambient_light_energy = _base_ambient_energy * _ambient_boost * ambient_mult
		env.background_color = night_bg_color.lerp(noon_bg_color, day_pct)

		# Throttle ProceduralSkyMaterial updates to avoid expensive radiance re-bakes every frame.
		if env.sky and env.sky.sky_material is ProceduralSkyMaterial \
				and absf(day_pct - _last_sky_day_pct) >= _sky_update_threshold:
			var sky_mat: ProceduralSkyMaterial = env.sky.sky_material
			sky_mat.sky_top_color = night_sky_top_color.lerp(noon_sky_top_color, day_pct)
			sky_mat.sky_horizon_color = night_sky_horizon_color.lerp(noon_sky_horizon_color, day_pct)
			sky_mat.ground_horizon_color = sky_mat.sky_horizon_color
			sky_mat.sky_energy_multiplier = lerpf(night_sky_energy, noon_sky_energy, day_pct)
			_last_sky_day_pct = day_pct

		if not suppress_fog:
			env.fog_light_color = night_fog_color.lerp(noon_fog_color, day_pct)
			env.fog_density = maxf(lerpf(night_fog_density, noon_fog_density, day_pct), fog_min_density)
			env.fog_depth_begin = lerpf(night_fog_depth_begin, noon_fog_depth_begin, day_pct) * fog_distance_scale / _fog_mult
			env.fog_depth_end = lerpf(night_fog_depth_end, noon_fog_depth_end, day_pct) * fog_distance_scale / _fog_mult

			if ocean_material:
				ocean_material.set_shader_parameter("env_fog_color", env.fog_light_color)
				ocean_material.set_shader_parameter("env_fog_begin", env.fog_depth_begin)
				ocean_material.set_shader_parameter("env_fog_end", env.fog_depth_end)
				ocean_material.set_shader_parameter("env_fog_curve", env.fog_depth_curve)
				ocean_material.set_shader_parameter("env_fog_density", env.fog_density if (env.fog_enabled or fancy_lighting) else 0.0)
				ocean_material.set_shader_parameter("reflection_boost", 1.0 if fancy_lighting else 0.0)

			_apply_fancy_lighting(env, day_pct)


func _apply_fancy_lighting(env: Environment, day_pct: float) -> void:
	var supports_fancy := RenderingServer.get_current_rendering_method() == "forward_plus" and not OS.has_feature("web")
	env.glow_enabled = glow_enabled
	if fancy_lighting and supports_fancy:
		env.fog_enabled = false
		env.ssao_enabled = true
		env.volumetric_fog_enabled = true
		env.volumetric_fog_density = lerpf(night_volumetric_density, noon_volumetric_density, day_pct)
		env.volumetric_fog_albedo = env.fog_light_color
		env.volumetric_fog_emission = env.fog_light_color * lerpf(night_volumetric_emission_strength, noon_volumetric_emission_strength, day_pct)
		env.volumetric_fog_length = maxf(noon_fog_depth_end * fog_distance_scale / _fog_mult, 64.0)
	else:
		env.fog_enabled = true
		env.ssao_enabled = false
		if supports_fancy:
			env.volumetric_fog_enabled = false


func _update_clouds(delta: float) -> void:
	if cloud_layer == null:
		return
	cloud_layer.visible = clouds_enabled
	if ocean_material:
		ocean_material.set_shader_parameter("cloud_reflection", 1.0 if clouds_enabled else 0.0)
	if not clouds_enabled:
		return

	var day_pct := clampf(sun_height(), 0.0, 1.0)
	_cloud_offset += cloud_wind * delta

	var camera := get_viewport().get_camera_3d()
	if camera:
		cloud_layer.global_position = Vector3(camera.global_position.x, cloud_height, camera.global_position.z)

	var to_sun := Vector2(sun.global_transform.basis.z.x, sun.global_transform.basis.z.z) if sun else Vector2.ZERO
	var cloud_col := night_cloud_color.lerp(noon_cloud_color, day_pct)
	var shade_col := night_cloud_shade_color.lerp(noon_cloud_shade_color, day_pct)

	for material in [cloud_layer.material_override as ShaderMaterial, ocean_material]:
		if material == null:
			continue
		material.set_shader_parameter("cloud_height", cloud_height)
		material.set_shader_parameter("cloud_offset", _cloud_offset)
		material.set_shader_parameter("cloud_coverage", cloud_coverage)
		material.set_shader_parameter("cloud_color", cloud_col)
		material.set_shader_parameter("cloud_shade_color", shade_col)
		if to_sun.length_squared() > 0.000001:
			material.set_shader_parameter("cloud_sun_dir", to_sun.normalized())
