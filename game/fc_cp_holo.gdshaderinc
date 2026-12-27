// The control point's holographic emblem, shared by the HUD row and the world marker. All motion is TIME here, so no
// script runs per frame: scripts only set the owner's colour and the capture's colour and progress when they change.

uniform vec4 tint : source_color = vec4(0.7, 0.85, 0.95, 1.0);
uniform vec4 capture_tint : source_color = vec4(1.0);
uniform float progress = 0.0;
uniform float locked = 0.0;

float holo_hex(vec2 p, float r) {
	p = abs(p);
	return max(p.x * 0.866025 + p.y * 0.5, p.y) - r;
}

float holo_line(float d, float half_width, float soft) {
	return 1.0 - smoothstep(half_width, half_width + soft, abs(d));
}

// p runs -1..1 across the quad, y down.
vec4 holo_emblem(vec2 p, float time) {
	float r = length(p);
	float turn = atan(p.x, -p.y) / TAU + 0.5;
	float px = fwidth(r) + 0.002;
	float hex = holo_hex(p.yx, 0.56);
	float taking = step(0.001, progress);
	float pulse = 1.0 + taking * 0.35 * sin(time * 7.0);

	// Glass plate: dark at the middle for the letter, lit toward the rim, with drifting scanlines and a sweep.
	float inside = 1.0 - smoothstep(-px, px, hex);
	float rim = smoothstep(-0.36, 0.0, hex);
	float scan = 0.82 + 0.18 * step(0.5, fract(p.y * 9.0 - time * 1.4));
	float sweep = pow(max(0.0, 1.0 - abs(p.y - (fract(time * 0.35) * 3.0 - 1.5)) * 4.0), 2.0);
	vec3 plate = mix(vec3(0.02, 0.05, 0.09), tint.rgb * 0.75, 0.15 + 0.6 * rim) * scan + tint.rgb * sweep * 0.35;
	vec4 col = vec4(plate, inside * 0.8);

	// Bright edge, a fainter inner one and a halo.
	vec3 bright = mix(tint.rgb, vec3(1.0), 0.28);
	float edge = holo_line(hex, 0.025, px);
	float inner = holo_line(hex + 0.1, 0.006, px) * 0.55;
	float halo = exp(-max(hex, 0.0) * 11.0) * step(0.0, hex) * 0.45 * pulse;
	col.rgb = mix(col.rgb, bright, max(edge, inner));
	col.a = max(col.a, max(edge, inner));
	if (col.a < halo) {
		col = vec4(tint.rgb, halo);
	}

	// A soft dark disc behind it all, so the light lines still read against a bright sky.
	float backing = 0.5 * (1.0 - smoothstep(0.62, 1.0, r));
	if (col.a < backing) {
		col = vec4(mix(vec3(0.01, 0.03, 0.06), col.rgb, col.a / backing), backing);
	}

	// Three broken arcs turning outside it, and fine ticks turning the other way.
	float arcs = holo_line(r - 0.76, 0.018, px) * step(0.3, fract(turn * 3.0 + time * 0.12));
	float ticks = holo_line(r - 0.95, 0.022, px) * step(0.7, fract(turn * 36.0 - time * 0.6)) * 0.6;
	float deco = max(arcs, ticks);
	col.rgb = mix(col.rgb, bright, deco);
	col.a = max(col.a, deco);

	// The capture: an arc filling clockwise from the top in the capturing side's colour, over a dim track.
	if (taking > 0.0) {
		float from_top = fract(turn + 0.5);
		float track = holo_line(r - 0.855, 0.05, px);
		float fill = track * step(from_top, progress);
		float head = holo_line(r - 0.855, 0.07, px) * holo_line(from_top - progress, 0.008, 0.008);
		col = mix(col, vec4(0.02, 0.05, 0.09, 0.75), track);
		col = mix(col, vec4(capture_tint.rgb * pulse, 1.0), fill);
		col = mix(col, vec4(1.0), head);
	}

	// A locked point: greyed, hatched.
	float hatch = step(0.6, fract((p.x + p.y) * 6.0));
	col.rgb = mix(col.rgb, vec3(dot(col.rgb, vec3(0.3, 0.59, 0.11))) * (0.6 + 0.25 * hatch), locked * 0.7);
	col.a *= 1.0 - locked * 0.2;
	return col;
}
