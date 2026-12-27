shader_type spatial;
// The thread of light from the point up to its marker; depth tested, so it only shows where the point is in sight.
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec4 tint : source_color = vec4(0.7, 0.85, 0.95, 1.0);

void vertex() {
	vec3 up = normalize(MODEL_MATRIX[1].xyz);
	vec3 to_eye = INV_VIEW_MATRIX[3].xyz - MODEL_MATRIX[3].xyz;
	vec3 side = normalize(cross(up, to_eye));
	vec3 world = MODEL_MATRIX[3].xyz + side * VERTEX.x + up * VERTEX.y;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world, 1.0);
}

void fragment() {
	float across = abs(UV.x * 2.0 - 1.0);
	float core = exp(-across * across * 40.0) + exp(-across * 4.0) * 0.25;
	float rise = 0.65 + 0.35 * step(0.55, fract(UV.y * 7.0 + TIME * 0.9));
	ALBEDO = tint.rgb;
	ALPHA = core * rise * smoothstep(0.0, 0.5, UV.y) * 0.7;
}
