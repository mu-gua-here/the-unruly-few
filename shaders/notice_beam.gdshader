shader_type spatial;
render_mode blend_add, unshaded, cull_back, depth_draw_never, shadows_disabled, fog_disabled;

// The beam of light that rises from the notice board: bright at the base, fading as it climbs, soft at the edges,
// with faint streaks drifting upwards. NoticeBoard drives colour / intensity / pulse_speed to show what the board needs.

uniform vec4 beam_color : source_color = vec4(1.0, 0.82, 0.38, 1.0);
uniform float intensity : hint_range(0.0, 4.0) = 0.6;
uniform float pulse_speed = 1.0;
uniform float beam_height = 30.0; // must match the cylinder mesh's height

varying float t; // 0 at the foot of the beam, 1 at the top

void vertex() {
	t = clamp((VERTEX.y + beam_height * 0.5) / beam_height, 0.0, 1.0);
}

void fragment() {
	float facing = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float core = pow(facing, 1.6); // bright down the middle, soft at the silhouette
	float rise = pow(1.0 - t, 1.4); // fades out towards the sky
	float foot = smoothstep(0.0, 0.03, t); // no hard edge where the beam meets the ground
	float streak = 0.8 + 0.2 * sin(t * 40.0 - TIME * 3.0 * pulse_speed);
	float pulse = 0.85 + 0.15 * sin(TIME * pulse_speed * 2.0);
	ALBEDO = beam_color.rgb;
	ALPHA = clamp(core * rise * foot * streak * pulse * intensity, 0.0, 1.0);
}
