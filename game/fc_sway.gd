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
## Whether the sprint key is taken for the held breath; the state then still has to hear that it came up.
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


## Makes the state on first use (gs-sim's client loop asks once); null in a build without it.
# hot-script: hook once a client
func make_state() -> RefCounted:
	if _aim == null and available():
		var script := FcNewerApi.script_of(&"AwAimSway")
		if script != null:
			_aim = script.new() as RefCounted
	return _aim
