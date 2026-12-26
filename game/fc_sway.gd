extends RefCounted
## Aim sway and the sniper's held breath in this game: fc_weapons' `AwAimSway` under the server's `fc_sway*` and
## `fc_breath*` cvars. It turns the local player's view, so the shot goes where the swaying sights point. A build
## whose fc_weapons is older than [constant LEVEL] has no sway and every call here does nothing.

const FcNewerApi := preload("fc_newer_api.gd")
const LEVEL := 86
## [AwAimSway]'s sounds, by the id it names them with: the files are fc_weapons' `assets/sounds/breath/`.
const SOUNDS: Array[StringName] = [&"breath_in", &"breath_out", &"breath_gasp"]
const SOUND_DIR := "res://addons/fc_weapons/assets/sounds/breath"

var _aim: RefCounted = null
## Whether the last [method take_dash] took the key; the state then still has to hear that it came up.
var _took := false


static func available() -> bool:
	return GSAddonApi.build_level("fc_weapons") >= LEVEL


## The server's rules (`AwSwayRules`), or null in a build without them.
static func make_rules() -> RefCounted:
	if not available():
		return null
	var script := FcNewerApi.script_of(&"AwSwayRules")
	return script.new() as RefCounted if script != null else null


## Keeps [param rules] on the server's values as [param source] reports them; nothing without rules.
static func follow(rules: RefCounted, source: Object) -> void:
	if rules != null:
		rules.call(&"follow_cvars", source)


## The sway sounds' defs, none in a build without them.
static func sound_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	if not available():
		return out
	for id in SOUNDS:
		var def := GSAudioDef.new()
		def.id = id
		def.bus = &"SFX"
		def.max_concurrent = 1
		def.priority = 90
		def.path = SOUND_DIR.path_join("%s.ogg" % id)
		out.append(def)
	return out


## The state under [param rules], made on first use; null without rules.
func _state(rules: RefCounted) -> RefCounted:
	if _aim == null and rules != null:
		var script := FcNewerApi.script_of(&"AwAimSway")
		if script != null:
			_aim = script.new() as RefCounted
	if _aim != null:
		_aim.set(&"rules", rules)
	return _aim


## Turns [param sampler]'s view by this frame's sway and plays the breath sounds.
func frame(delta: float, game: Object, player: Object, sampler: GSFpsSampler, audio: GSAudioManager, key_held: bool, active: bool) -> void:
	var state := _state(game.get(&"sway_rules") as RefCounted if game != null else null)
	if state == null or player == null:
		return
	# The sway replaces the scoped camera's drawn breathing, which moved the picture and not the shot.
	player.set(&"sway_moves_aim", float(state.get(&"rules").get(&"scale")) > 0.0)
	var arsenal: GSWeaponArsenal = player.get(&"arsenal")
	var def: GSWeaponDef = arsenal.current_def() if arsenal != null else null
	var fitting: GSWeaponFitting = arsenal.fitting_ref(arsenal.current_slot()) if def != null else null
	var ids: Array = fitting.ids() if fitting != null else []
	var moved: Vector2 = state.call(&"step", delta, def, ids, bool(player.get(&"aim_held")), key_held, active and def != null)
	if moved != Vector2.ZERO and sampler != null:
		# look_at_angles drops the mouse motion not yet applied, so apply it first.
		var _now := sampler.look_now()
		sampler.look_at_angles(sampler.yaw + moved.x, sampler.pitch + moved.y)
	for id: StringName in state.call(&"take_events"):
		if audio != null:
			var _v := audio.play(id)


## Takes the sprint key's bit off [param move] while it holds the breath behind a scope, so it does not dash, and
## undoes the press for a sprint toggle. Call after the aim is read for this tick. [param drives] false (typing, a
## menu) means no key is held. With dash on, the key stays taken after unscoping until it comes up.
func take_dash(move: GSFpsCommand, player: Object, sampler: GSFpsSampler, key_held: bool, drives: bool) -> void:
	# No key and none taken: the answer is no and the state has nothing to forget. That is nearly every tick.
	if not _took and not (drives and (key_held or move.is_pressed(GSFpsCommand.BUTTON_SPRINT))):
		return
	var controller := player.get(&"controller") as GSFpsController if player != null else null
	if _aim == null or controller == null:
		return
	var tunables: GSFpsTunables = controller.tunables
	# A tap shorter than a tick is only in the sampled command; a sprint toggle's bit is not the key.
	var held := drives and (key_held or (not tunables.sprint_toggle and move.is_pressed(GSFpsCommand.BUTTON_SPRINT)))
	var arsenal: GSWeaponArsenal = player.get(&"arsenal")
	var def: GSWeaponDef = arsenal.current_def() if arsenal != null else null
	_took = bool(_aim.call(&"takes_key", def, bool(player.get(&"aim_held")), held, tunables.dash_enabled)) # perf-lint: allow dynamic_call
	if not _took:
		return
	move.set_button(GSFpsCommand.BUTTON_SPRINT, false)
	if tunables.sprint_toggle and sampler != null:
		sampler.set(&"_sprint_on", false) # perf-lint: allow dynamic_call
