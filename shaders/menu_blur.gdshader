shader_type canvas_item;

// Main-menu backdrop blur: draws whatever is already on screen (the 3D SubViewport behind it) blurred,
// darkened a touch and with a soft vignette so the menu text stays readable.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float blur_lod : hint_range(0.0, 6.0) = 2.5;
uniform vec4 tint : source_color = vec4(0.05, 0.06, 0.09, 1.0);
uniform float tint_strength : hint_range(0.0, 1.0) = 0.35;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.5;

void fragment() {
	vec3 col = textureLod(screen_tex, SCREEN_UV, blur_lod).rgb;
	col = mix(col, tint.rgb, tint_strength);
	float d = distance(SCREEN_UV, vec2(0.5));
	col *= 1.0 - smoothstep(0.35, 0.85, d) * vignette_strength;
	COLOR = vec4(col, 1.0);
}
