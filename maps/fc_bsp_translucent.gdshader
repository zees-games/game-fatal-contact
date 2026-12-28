shader_type spatial;
// The translucent twin of `fc_bsp_lightmapped.gdshader`: identical but for the ALPHA
// write at the end, which is the whole difference, because writing ALPHA at all is what
// puts a spatial shader in the transparent pass. Only a surface whose map material said
// `$translucent` or `$alphatest` (glass, a grate, a masked sign) gets this one; see the
// other file for why everything else must not.
render_mode unshaded, cull_back;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D lightmap_tex : source_color, filter_linear, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float uv_scale = 1.0;
uniform float ambient : hint_range(0.0, 1.0) = 0.20;
uniform float lift : hint_range(0.3, 1.0) = 0.55;
uniform float light_boost : hint_range(0.0, 4.0) = 1.35;

// The weather, time of day and level brightness over the baked light (GSSimSkyLight); the defaults change nothing.
uniform float gs_sky_flat = 0.0;
uniform vec3 gs_sky_mul = vec3(1.0);
uniform float gs_sky_lamps = 0.0;

// Flattens the baked sun shadows toward one shade, then tints and dims; a lamp's texels stay lit.
vec3 gs_sky_light(vec3 light, vec3 baked) {
	float y = max(dot(light, vec3(0.299, 0.587, 0.114)), 0.001);
	float lamp = gs_sky_lamps * smoothstep(0.85, 0.98, dot(baked, vec3(0.299, 0.587, 0.114)));
	return light * ((y + (0.8 - y) * gs_sky_flat) / y) * mix(gs_sky_mul, vec3(1.0), lamp);
}

void fragment() {
	vec4 base = texture(albedo_tex, UV * uv_scale) * tint;
	vec3 lm = texture(lightmap_tex, UV2).rgb;
	ALBEDO = base.rgb * gs_sky_light(pow(lm, vec3(lift)) * light_boost + ambient, lm);
	ALPHA = base.a;
}
