@tool
extends RefCounted

## The server's say over hurt voices, the blood on the screen and the gun's sway when hit: the `fc_hurt_voice*`,
## `fc_blood_screen*` and `fc_hurt_sway*` cvars. Bound by
## the module (replicated) and followed by a client through its link. Presentation only: nothing here touches the simulation.

## `name: [property, description, min, max]`; a max below the min is open ended.
const SPECS := {
	"fc_hurt_voice": [&"voice", "1: players grunt when hurt, in their avatar's voice", 0.0, 1.0],
	"fc_hurt_voice_others": [&"others", "1: you also hear other players hurt, from where they stand", 0.0, 1.0],
	"fc_hurt_voice_volume": [&"volume", "Loudness of hurt voices (0 silent)", 0.0, -1.0],
	"fc_hurt_voice_pitch": [&"pitch", "Multiplies the pitch of every hurt voice", 0.1, -1.0],
	"fc_hurt_voice_cooldown_ms": [&"cooldown_ms", "Least time between one player's grunts (0 = none)", 0.0, -1.0],
	"fc_hurt_voice_min_damage": [&"min_damage", "Least health lost that draws a grunt", 0.0, -1.0],
	"fc_hurt_voice_range": [&"hear_range", "Metres another player's grunt carries (0 = no limit of its own)", 0.0, -1.0],
	"fc_hurt_voice_default": [&"default_voice", "Voice of an avatar with none of its own: man, gruff or light", 0.0, -1.0],
	"fc_hurt_voice_map": [&"voice_map", "Avatar body to voice, body=voice,... (others use fc_hurt_voice_default; \"none\" silences one)", 0.0, -1.0],
	"fc_death_eyes": [&"death_eyes", "1: when you die you keep looking through your body's eyes until the death cam ends", 0.0, 1.0],
	"fc_blood_screen": [&"blood", "1: blood spatters the edge of your view when hurt (a player's gore setting still hides it)", 0.0, 1.0],
	"fc_blood_screen_opacity": [&"blood_opacity", "Strongest the screen blood gets, 0 to 1", 0.0, 1.0],
	"fc_blood_screen_health": [&"blood_health", "Health fraction below which blood stays on the screen (0 = only the hit spatter)", 0.0, 1.0],
	"fc_blood_screen_hit": [&"blood_hit", "Spatter a 50 damage hit adds, 0 to 1 (0 = none)", 0.0, 1.0],
	"fc_blood_screen_fade_sec": [&"blood_fade_sec", "Seconds a hit's spatter takes to fade (0 = no spatter)", 0.0, -1.0],
	"fc_grenade_stun": [&"stun", "A grenade going off close stuns you (slower mouse, swimming sights), a multiplier on how long (0 = off)", 0.0, -1.0],
	"fc_grenade_stun_radius": [&"stun_radius", "Metres from a blast within which it stuns, harder the closer (0 = off)", 0.0, -1.0],
	"fc_grenade_stun_sec": [&"stun_sec", "Seconds the worst stun lasts", 0.0, -1.0],
	"fc_hurt_sway": [&"sway", "A hit knocks the gun in your hands, a multiplier (0 or -1 = off)", -1.0, -2.0],
	"fc_hurt_sway_degrees": [&"sway_degrees", "How far a 40 damage hit turns the gun, degrees (0 or -1 = off)", -1.0, -2.0],
	"fc_hurt_sway_sec": [&"sway_sec", "Seconds the sway takes to settle (0 or -1 = off)", -1.0, -2.0],
	"fc_hurt_sway_aimed": [&"sway_aimed", "Share of the sway left while aiming, 0 to 1 (0 or -1 = none while aimed)", -1.0, 1.0],
}

var voice := true
var others := true
var volume := 1.0
var pitch := 1.0
var cooldown_ms := 700
var min_damage := 5.0
var hear_range := 28.0
var default_voice := "man"
var voice_map := "fc_body_trooper=gruff,fc_body_scout=light,fc_body_kenney_b=light,fc_body_kenney_d=gruff," \
	+ "fc_body_kenney_f=light,fc_body_kenney_h=gruff,fc_body_kenney_k=light,fc_body_kenney_m=gruff"
var death_eyes := true
var blood := true
var blood_opacity := 0.55
var blood_health := 0.6
var blood_hit := 0.5
var blood_fade_sec := 2.5
var stun := 1.0
var stun_radius := 16.0
var stun_sec := 6.0
var sway := 1.0
var sway_degrees := 2.5
var sway_sec := 0.7
var sway_aimed := 0.35


## The voice [param body] speaks with.
func voice_of(body: StringName) -> String:
	for pair in voice_map.split(",", false):
		var parts := pair.split("=")
		if parts.size() == 2 and parts[0].strip_edges() == String(body):
			return parts[1].strip_edges()
	return default_voice


## Registers the cvars through [param add], shaped `(name, default, description, flags) -> cvar`.
func bind_cvars(add: Callable, flags: int = 0) -> Array:
	var made: Array = []
	for cvar_name: String in SPECS:
		var spec: Array = SPECS[cvar_name]
		var value: Variant = get(spec[0])
		var text := ("1" if value else "0") if value is bool else str(value)
		var cvar: Object = add.call(cvar_name, text, String(spec[1]), flags)
		if cvar == null:
			continue
		if float(spec[3]) >= float(spec[2]) and cvar.has_method(&"with_range"):
			cvar.call(&"with_range", float(spec[2]), float(spec[3]))
		if cvar.has_signal(&"changed"):
			cvar.connect(&"changed", _on_cvar_changed.bind(cvar_name, cvar))
		if cvar.has_method(&"get_string"):
			var _applied := set_cvar(cvar_name, String(cvar.call(&"get_string")))
		made.append(cvar)
	return made


## Keeps these rules on a server's values, as [param source] (the `GSClientLink`) reports them.
func follow_cvars(source: Object) -> bool:
	if source == null or not is_instance_valid(source):
		return false
	if not source.has_method(&"replicated_cvar") or not source.has_signal(&"replicated_cvar_changed"):
		return false
	for cvar_name: String in SPECS:
		var held := String(source.call(&"replicated_cvar", cvar_name, ""))
		if held != "":
			var _applied := set_cvar(cvar_name, held)
	if not source.is_connected(&"replicated_cvar_changed", _on_replicated):
		source.connect(&"replicated_cvar_changed", _on_replicated)
	return true


## Applies one cvar by name. False for another's name or a number that does not parse.
func set_cvar(cvar_name: String, value: String) -> bool:
	if not SPECS.has(cvar_name):
		return false
	var spec: Array = SPECS[cvar_name]
	var property: StringName = spec[0]
	var text := value.strip_edges()
	var held: Variant = get(property)
	if held is String:
		set(property, text)
		return true
	if not text.is_valid_float():
		return false
	var number := maxf(text.to_float(), float(spec[2]))
	if float(spec[3]) >= float(spec[2]):
		number = minf(number, float(spec[3]))
	if held is bool:
		set(property, number != 0.0)
	elif held is int:
		set(property, int(number))
	else:
		set(property, number)
	return true


func _on_cvar_changed(_old: Variant, _new: Variant, cvar_name: String, cvar: Object) -> void:
	var _applied := set_cvar(cvar_name, String(cvar.call(&"get_string")))


func _on_replicated(cvar_name: String, value: String) -> void:
	var _applied := set_cvar(cvar_name, value)
