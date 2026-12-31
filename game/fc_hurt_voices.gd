extends GSSimFcHurtVoicesNode

## Who grunts when hurt, in the voice of the body drawn ([FcHurtRules.voice_of], `fc_hurt_voice*`), when health falls in the
## snapshots, so nothing new crosses the wire. Your own is flat, others' positional; lethal damage is left to the death cry.
## The recordings are CC0 (licence.json, tools/make_hurt_voices.py).

const FcAvatars := preload("fc_avatars.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")

const VOICES: Array[String] = ["man", "gruff", "light"]
const IDS := {"man": &"hurt_voice_man", "gruff": &"hurt_voice_gruff", "light": &"hurt_voice_light"}
const SELF_IDS := {"man": &"hurt_voice_man_self", "gruff": &"hurt_voice_gruff_self", "light": &"hurt_voice_light_self"}
const TAKES := 3
const DIR := "res://assets/audio/hurt"

var game: Object = null
## The presentation, for its audio manager and the camera-less tests.
var presentation: Object = null
## `() -> Node`: the local player.
var local_fn: Callable = Callable()
## `() -> Vector3`: where the listener is.
var ear_fn: Callable = Callable()

var _last_msec: Dictionary = {}  # player id -> when they last grunted
## gs-sim keeps the last observed health of each player.
var _native := GSSimCrowdLook.new()


static func sound_id(voice: String, flat: bool) -> StringName:
	return SELF_IDS[voice] if flat else IDS[voice]


## Each voice twice: positional for the others, flat for your own.
static func add_to(catalogue: GSAudioCatalogue) -> void:
	var dir: String = preload("fc_paths.gd").rebase(DIR)
	for voice in VOICES:
		for flat in [false, true]:
			var def := GSAudioDef.new()
			def.id = sound_id(voice, flat)
			def.bus = &"SFX"
			var takes := PackedStringArray()
			for i in range(TAKES):
				takes.append(dir.path_join("%s_%d.ogg" % [voice, i]))
			def.path = takes[0]
			def.variants = takes
			def.pitch_min = 0.95
			def.pitch_max = 1.05
			def.max_concurrent = 1 if flat else 3
			def.priority = 89 if flat else 70
			if not flat:
				def.kind = GSAudioDef.Kind.POSITIONAL_3D
				def.unit_size = 6.0
				def.max_distance = 45.0
			catalogue.add(def)
