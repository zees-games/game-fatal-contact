shader_type spatial;
// Seen through walls: no depth test. The quad faces the camera and keeps one size on screen at any distance.
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "res://game/fc_cp_holo.gdshaderinc"

void vertex() {
	vec4 centre = VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0);
	POSITION = PROJECTION_MATRIX * vec4(centre.xyz + VERTEX * max(-centre.z, 0.1), 1.0);
}

void fragment() {
	vec4 col = holo_emblem(UV * 2.0 - 1.0, TIME);
	ALBEDO = col.rgb;
	ALPHA = col.a * 0.95;
}
