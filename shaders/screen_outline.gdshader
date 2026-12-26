shader_type canvas_item;

uniform vec4 outline_color : source_color = vec4(1.0, 0.85, 0.1, 1.0);
uniform float outline_width : hint_range(0.5, 12.0) = 3.0;

void fragment() {
	float center_a = texture(TEXTURE, UV).a;
	if (center_a > 0.1) {
		COLOR = vec4(0.0);
	} else {
		float max_a = 0.0;
		const int SAMPLES = 12;
		for (int i = 0; i < SAMPLES; i++) {
			float angle = float(i) * 6.2831853 / float(SAMPLES);
			vec2 offset = vec2(cos(angle), sin(angle)) * outline_width * TEXTURE_PIXEL_SIZE;
			max_a = max(max_a, texture(TEXTURE, UV + offset).a);
		}
		COLOR = vec4(outline_color.rgb, outline_color.a * smoothstep(0.1, 0.5, max_a));
	}
}
