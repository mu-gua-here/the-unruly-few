shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, depth_test_disabled, blend_mix;

// The tracked citizen ("Track position" in the selection panel): the same yellow highlight as selectable_outline, but
// drawn through walls, trees and huts and on top of everything (depth test off + the highest render priority on the
// material), so the player can always see where the citizen is.

uniform vec4 outline_color : source_color = vec4(1.0, 0.85, 0.1, 1.0);
uniform float rim_power : hint_range(0.5, 6.0) = 2.0;
uniform float fill_strength : hint_range(0.0, 1.0) = 0.5;

void fragment() {
	float rim = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), rim_power);
	ALBEDO = outline_color.rgb;
	ALPHA = clamp(fill_strength + rim, 0.0, 1.0);
}
