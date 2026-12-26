extends ColorRect

## Blood on the edge of the view: a little for each hit, fading, and a little that stays while badly hurt. Drawn by a
## shader, so there is no art. The server's `fc_blood_screen*` cvars decide how much; a player's gore setting hides it.

const SHADER := """
shader_type canvas_item;
uniform float amount = 0.0;
uniform float aspect = 1.777;
uniform float seed = 0.0;
// How far out from the middle the first drop shows.
uniform float inner = 0.72;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7)) + seed) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	// Nothing over the middle of the view: only past this does any drop show.
	float edge = smoothstep(inner, 1.3, length(p));
	vec2 q = vec2(UV.x * aspect, UV.y);
	vec2 warp = vec2(noise(q * 23.0), noise(q * 23.0 + 7.3)) * 0.035;
	float blots = noise((q + warp) * 9.0) * 0.7 + noise((q + warp) * 21.0) * 0.3;
	float drops = noise((q + warp) * 46.0);
	// More hurt lowers the bar a blot has to clear, so the spatter spreads rather than only darkening.
	float bar = 0.82 - 0.24 * amount;
	float a = max(smoothstep(bar, bar + 0.07, blots), smoothstep(bar + 0.08, bar + 0.13, drops) * 0.8);
	float depth = mix(0.75, 1.0, noise(q * 60.0));
	COLOR = vec4(vec3(0.36, 0.0, 0.01) * depth, a * edge * COLOR.a);
}
"""

var _spatter := 0.0
var _last := -1.0


func _init() -> void:
	name = "Blood"
	var shader := Shader.new()
	shader.code = SHADER
	var made := ShaderMaterial.new()
	made.shader = shader
	material = made
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	modulate.a = 0.0


## The strength for a player at [param fraction] of full health (below 0: dead or nothing to follow), [param delta] seconds
## on from the last call. 0 is no blood.
func follow(fraction: float, delta: float, rules: Object) -> float:
	if fraction < 0.0 or rules == null or not rules.blood:
		_spatter = 0.0
		_last = -1.0
		return 0.0
	if _last >= 0.0 and fraction < _last - 0.001 and rules.blood_fade_sec > 0.0:
		if _spatter <= 0.0:
			# A fresh wound lands somewhere new.
			(material as ShaderMaterial).set_shader_parameter(&"seed", randf() * 100.0)
		# Health is a fraction of 100 here: 0.5 lost is the 50 damage the cvar speaks of.
		_spatter = minf(1.0, _spatter + (_last - fraction) * 2.0 * rules.blood_hit)
	elif rules.blood_fade_sec > 0.0:
		_spatter = maxf(0.0, _spatter - delta / rules.blood_fade_sec)
	else:
		_spatter = 0.0
	_last = fraction
	var held := 0.0
	if rules.blood_health > 0.0:
		held = clampf((rules.blood_health - fraction) / rules.blood_health, 0.0, 1.0) * 0.7
	return minf(1.0, maxf(held, _spatter))


## A death's spatter lands somewhere new and reaches further into the view than a wound's.
func death_look(dead: bool) -> void:
	var made := material as ShaderMaterial
	made.set_shader_parameter(&"inner", 0.35 if dead else 0.72)
	if dead:
		made.set_shader_parameter(&"seed", randf() * 100.0)


func draw_strength(strength: float, opacity: float) -> void:
	modulate.a = opacity if strength > 0.0 else 0.0
	visible = modulate.a > 0.0
	if visible:
		var made := material as ShaderMaterial
		made.set_shader_parameter(&"amount", strength)
		made.set_shader_parameter(&"aspect", size.x / maxf(size.y, 1.0))
