shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, blend_mix;

// Outline for anything the player can interact with (trees, bushes, stumps, logs, fruit, citizens, ...).
// Used as a material_overlay, so it never recolours the object: the mesh is drawn a second time with its front faces
// culled and its triangles grown OUTWARDS IN SCREEN SPACE by outline_width pixels. Only the ring that sticks out past the
// object's 2D silhouette is visible; the object covers the rest.
//
// Everything happens on the 2D (clip space) triangles: the vertex is moved sideways on the screen, never in depth, so the
// outline keeps the object's own depth. (The previous version pushed along the 3D normal, which sank the ring into the
// ground when viewed from above.) depth_bias pulls the ring a hair toward the camera so ground and neighbouring
// geometry at the same depth can't swallow it.
//
// Which way a vertex is pushed on screen:
//  - where the surface is turned sideways to the camera: along its normal (xy of the view-space normal);
//  - where it faces the camera or away from it (tips, tops, caps) that direction vanishes, so it falls back to the
//    direction from the object's centre on screen to the vertex;
//  - radial_blend adds some of that centre direction everywhere, which keeps low-poly (flat-normal) meshes closed at their
//    hard edges. The centre is the mesh's own bounding-box centre (outline_center, an instance uniform HoverOutline sets per
//    mesh), so it is right for a fruit and for a tree alike.

uniform vec4 outline_color : source_color = vec4(1.0, 0.85, 0.1, 1.0);
uniform float outline_width : hint_range(0.5, 12.0) = 3.0;
uniform float radial_blend : hint_range(0.0, 1.0) = 0.25;
// Centre of the mesh in its own space (set per mesh through set_instance_shader_parameter, see HoverOutline._apply)
instance uniform vec3 outline_center = vec3(0.0, 0.8, 0.0);
// depth_bias is 0 by default: the sign that moves toward the camera differs between renderers (Forward+ uses reversed
// depth, Compatibility does not). If the ring is clipped by the ground, try a small positive value, else a negative one.
uniform float depth_bias : hint_range(-0.01, 0.01) = 0.0;

void vertex() {
	vec4 view_pos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	view_pos.z += 0.02; // pull slightly toward the camera in view space so grazing angles don't clip into the mesh or ground
	vec4 clip = PROJECTION_MATRIX * view_pos;

	// the object's centre on screen
	vec4 center_view = MODELVIEW_MATRIX * vec4(outline_center, 1.0);
	vec4 center_clip = PROJECTION_MATRIX * center_view;
	vec2 radial = clip.xy / clip.w - center_clip.xy / center_clip.w;
	vec2 radial_dir = length(radial) > 0.0001 ? normalize(radial) : vec2(0.0, 1.0);

	vec3 n = normalize(mat3(MODELVIEW_MATRIX) * NORMAL);
	float side = length(n.xy); // 1 = turned sideways to the camera, 0 = facing it / away
	vec2 normal_dir = side > 0.0001 ? n.xy / side : radial_dir;
	vec2 dir = mix(radial_dir, normal_dir, smoothstep(0.0, 0.6, side));
	dir = normalize(mix(dir, radial_dir, radial_blend));

	// pixels -> clip space (clip.xy / clip.w spans 2 units across the viewport)
	clip.xy += dir * outline_width * 2.0 / VIEWPORT_SIZE * clip.w;
	clip.z -= depth_bias * clip.w;
	POSITION = clip;
}

void fragment() {
	ALBEDO = outline_color.rgb;
}
