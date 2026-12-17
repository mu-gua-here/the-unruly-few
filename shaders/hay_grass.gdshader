shader_type spatial;

uniform vec4 albedo_color : source_color = vec4(0.86, 0.72, 0.28, 1.0);
uniform float wind_speed = 2.2;
uniform float sway_strength = 0.16;
uniform vec2 wind_dir = vec2(0.85, 0.52);

void vertex() {
	float tip = 1.0 - UV.y;
	float weight = tip * tip;
	vec3 world_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float phase = dot(world_origin.xz, vec2(0.37, 0.53)) + dot(VERTEX.xz, vec2(3.1, 2.7));
	float gust = sin(TIME * wind_speed + phase) * 0.7 + sin(TIME * wind_speed * 2.1 + phase * 1.7) * 0.3;
	vec2 dir = normalize(wind_dir);
	VERTEX.xz += dir * gust * sway_strength * weight;
	VERTEX.y -= abs(gust) * sway_strength * 0.18 * weight;
}

void fragment() {
	float tip = 1.0 - UV.y;
	ALBEDO = mix(albedo_color.rgb * 0.85, albedo_color.rgb * 1.08, tip);
	ROUGHNESS = 0.88;
}
