shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

// A zone's outline: a coloured line with a black edge on both sides (like selector.png). The mesh's UV.x is the distance along
// the outline in world units and UV.y runs across it (0 and 1 are the two edges).

uniform vec4 line_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 edge_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float alpha : hint_range(0.0, 1.0) = 0.5;
// Share of the half width taken by the black edge on each side
uniform float edge_fraction : hint_range(0.0, 0.9) = 0.4;
// 1 = the zone is being edited: the line turns into dashes that march along the outline. 0 = a plain solid line
uniform float animate : hint_range(0.0, 1.0) = 0.0;
uniform float dash_length = 0.7;
uniform float march_speed = 0.9;

void fragment() {
	float across = abs(UV.y - 0.5) * 2.0;
	vec3 col = line_color.rgb;
	if (animate > 0.5) {
		float phase = fract(UV.x / dash_length - TIME * march_speed);
		float lit = smoothstep(0.0, 0.12, phase) * (1.0 - smoothstep(0.5, 0.62, phase));
		col = mix(line_color.rgb * 0.3, min(line_color.rgb * 1.2, vec3(1.0)), lit);
	}
	ALBEDO = mix(col, edge_color.rgb, step(1.0 - edge_fraction, across));
	ALPHA = alpha;
}
