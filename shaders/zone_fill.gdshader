shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

// The inside of a zone's tiles: translucent diagonal stripes in the zone's colour over a faint tint, so it is clear which exact tiles
// belong to the zone. UV is the world position (x, z), so the stripes run on unbroken across tiles.

uniform vec4 fill_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
// Opacity between the stripes (a faint tint over the whole tile) and in them
uniform float base_alpha : hint_range(0.0, 1.0) = 0.12;
uniform float stripe_alpha : hint_range(0.0, 1.0) = 0.5;
// World units from one stripe to the next
uniform float stripe_period = 0.5;
// 1 = the zone is being edited: the stripes slide along. 0 = they stand still
uniform float animate : hint_range(0.0, 1.0) = 0.0;
uniform float march_speed = 0.4;

void fragment() {
	float t = (UV.x + UV.y) / stripe_period - animate * TIME * march_speed;
	float stripe = step(0.5, fract(t));
	ALBEDO = fill_color.rgb;
	ALPHA = mix(base_alpha, stripe_alpha, stripe);
}
