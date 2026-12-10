shader_type spatial;
// Flat low-poly ocean quad (pairs with scripts/water_surface.gd).
render_mode blend_mix, depth_draw_always, diffuse_lambert, specular_schlick_ggx, cull_disabled, fog_disabled;

group_uniforms Env_Fog;
uniform vec3 env_fog_color : source_color = vec3(0.86, 0.87, 0.9);
uniform float env_fog_begin = 20.0;
uniform float env_fog_end = 200.0;
uniform float env_fog_curve = 0.5;
uniform float env_fog_density = 0.0;

group_uniforms Water_Colors;
uniform vec3 deep_water_color : source_color = vec3(0.0, 0.6, 0.9);
uniform vec3 shallow_water_color : source_color = vec3(0.0, 0.6, 0.7);
uniform vec3 foam_color : source_color = vec3(0.9, 0.95, 1.0);
uniform float roughness : hint_range(0.0, 1.0) = 0.5;
uniform float water_alpha : hint_range(0.0, 1.0) = 0.3;
uniform float underwater_alpha : hint_range(0.0, 1.0) = 0.8;

group_uniforms Depth_Settings;
uniform float foam_distance : hint_range(0.001, 1.0, 0.001) = 0.05;
uniform float foam_stepping : hint_range(2.0, 100.0) = 100.0;
uniform float depth_distance : hint_range(0.1, 10.0) = 4.0;

group_uniforms Motion;
uniform float wave_speed : hint_range(0.0, 4.0) = 0.8;
uniform float ripple_strength : hint_range(0.0, 0.5) = 0.08;
uniform float ripple_scale : hint_range(0.05, 2.0) = 0.25;
uniform float foam_pulse : hint_range(0.0, 0.2) = 0.025;
uniform float aa_phase_start : hint_range(0.0, 3.0) = 0.35;
uniform float aa_phase_end : hint_range(0.1, 6.0) = 1.2;
uniform float aa_dist_start = 25.0;
uniform float aa_dist_end = 120.0;

group_uniforms Horizon_Fade;
uniform vec3 edge_fog_color : source_color = vec3(0.65, 0.78, 0.92);
uniform float fade_start = 100.0;
uniform float fade_end = 150.0;
uniform float edge_fog_max_strength : hint_range(0.0, 1.0) = 1.0;

uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;

varying vec3 v_world_pos;

float w_hash(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float w_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(w_hash(i), w_hash(i + vec2(1.0, 0.0)), u.x),
		mix(w_hash(i + vec2(0.0, 1.0)), w_hash(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float dist = length(v_world_pos.xz - CAMERA_POSITION_WORLD.xz);

	// Non-repeating ripples: 1-octave noise warp + 4 non-orthogonal, irrational-ratio waves.
	// Attenuated by distance and fwidth() to prevent distant grazing-angle specular aliasing.
	float t = TIME * wave_speed;
	vec2 p = v_world_pos.xz * ripple_scale;
	float ripple_fade = 1.0 - smoothstep(aa_dist_start, aa_dist_end, dist);

	float warp = w_noise(p * 0.45 + vec2(t * 0.12, -t * 0.09)) * 2.4;
	float a1 = dot(p, vec2(0.86, 0.51)) * 1.00 + t * 1.00 + warp;
	float a2 = dot(p, vec2(-0.42, 0.91)) * 1.37 - t * 0.83 + warp * 0.8;
	float a3 = dot(p, vec2(0.24, -0.97)) * 1.93 + t * 1.21 - warp * 0.6;
	float a4 = dot(p, vec2(-0.93, -0.36)) * 2.71 - t * 0.67 + warp * 0.5;

	// Per-wave filtering: fade a wave out once its phase advances more than ~half a radian per
	// pixel (fwidth(a) = radians/pixel), so sub-pixel ripples never reach the specular term.
	float f1 = 1.0 - smoothstep(aa_phase_start, aa_phase_end, fwidth(a1));
	float f2 = 1.0 - smoothstep(aa_phase_start, aa_phase_end, fwidth(a2));
	float f3 = 1.0 - smoothstep(aa_phase_start, aa_phase_end, fwidth(a3));
	float f4 = 1.0 - smoothstep(aa_phase_start, aa_phase_end, fwidth(a4));
	float w = (sin(a1) * f1 + sin(a2) * 0.8 * f2 + sin(a3) * 0.6 * f3 + sin(a4) * 0.4 * f4) * 0.35 * ripple_fade;
	vec2 grad =
		vec2(0.86, 0.51) * cos(a1) * 1.00 * f1 +
		vec2(-0.42, 0.91) * cos(a2) * 1.10 * f2 +
		vec2(0.24, -0.97) * cos(a3) * 1.16 * f3 +
		vec2(-0.93, -0.36) * cos(a4) * 1.08 * f4;

	vec3 world_normal = normalize(vec3(-grad.x * ripple_strength * ripple_fade, 1.0, -grad.y * ripple_strength * ripple_fade));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_normal, 0.0)).xyz);

	float depth = textureLod(depth_texture, SCREEN_UV, 0.0).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth * 2.0 - 1.0);
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	float water_depth = depth_distance;
	if (depth > 0.0 && depth < 1.0) {
		vec4 upos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		vec3 pixel_position = upos.xyz / upos.w;
		water_depth = abs(pixel_position.z - VERTEX.z);
	}
	if (!((water_depth < 1e4) || isnan(water_depth) || isinf(water_depth))) {
		water_depth = depth_distance;
	}

	float depth_blend = clamp(water_depth / depth_distance, 0.0, 1.0);
	vec3 water_base = mix(shallow_water_color, deep_water_color, depth_blend) + vec3(w * 0.03);
	bool underside = !FRONT_FACING;
	float dynamic_alpha = underside ? water_alpha * underwater_alpha : water_alpha;

	float dynamic_foam = max(0.0, foam_distance + sin(t * 1.5 + warp * 1.5 + v_world_pos.x * 0.17 - v_world_pos.z * 0.23) * foam_pulse);
	float stepped_depth = floor(water_depth * foam_stepping) / foam_stepping;
	float foam_mask = underside ? 0.0 : step(stepped_depth, dynamic_foam);
	vec3 result = mix(water_base, foam_color, foam_mask);
	float alpha = mix(dynamic_alpha, 1.0, foam_mask);

	float fade = smoothstep(fade_start, fade_end, dist) * edge_fog_max_strength;
	result = mix(result, edge_fog_color, fade);
	alpha = mix(alpha, 1.0, fade);

	if (!underside) {
		float fog_t = smoothstep(env_fog_begin, max(env_fog_end, env_fog_begin + 0.01), length(VERTEX));
		float fog_amount = pow(fog_t, env_fog_curve) * env_fog_density;
		result = mix(result, env_fog_color, fog_amount);
		alpha = mix(alpha, 1.0, fog_amount);
	}

	ALBEDO = result;
	ALPHA = alpha;
	ROUGHNESS = roughness;
	SPECULAR = 0.5;
}
