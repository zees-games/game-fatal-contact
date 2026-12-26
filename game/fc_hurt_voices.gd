extends Node

## Who grunts when hurt, in the voice of the body drawn ([FcHurtRules.voice_of], `fc_hurt_voice*`), when health falls in the
## snapshots, so nothing new crosses the wire. Your own is flat, others' positional; lethal damage is left to the death cry.
## The recordings are CC0 (licence.json, tools/make_hurt_voices.py).

const FcAvatars := preload("fc_avatars.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")
const CrowdLook := preload("fc_crowd_look.gd")

const VOICES: Array[String] = ["man", "gruff", "light"]
const IDS := {"man": &"hurt_voice_man", "gruff": &"hurt_voice_gruff", "light": &"hurt_voice_light"}
const SELF_IDS := {"man": &"hurt_voice_man_self", "gruff": &"hurt_voice_gruff_self", "light": &"hurt_voice_light_self"}
const TAKES := 3
const DIR := "res://assets/audio/hurt"
## Seconds between looks at the other players' health.
const LOOK_SEC := 0.05
## Damage that sounds at full strength.
const FULL_DAMAGE := 40.0

var game: Object = null
## The presentation, for its audio manager and the camera-less tests.
var presentation: Object = null
## `() -> Node`: the local player.
var local_fn: Callable = Callable()
## `() -> Vector3`: where the listener is.
var ear_fn: Callable = Callable()

var _health: Dictionary = {}  # player id -> health at the last look
var _last_msec: Dictionary = {}  # player id -> when they last grunted
var _since := 0.0
## gs-sim's look, holding the healths itself; null: the script's.
var _native: RefCounted = CrowdLook.make()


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


## The body [param player] is drawn with: the side's when it has one, else their own.
func body_of(player: Object) -> StringName:
	var avatar: GSAvatar = player.get(&"avatar")
	var id := int(player.get(&"player_id"))
	var body := FcTeamBodies.body_of(int(game.call(&"team_of", id)), id, avatar)
	if body == &"" and avatar != null:
		body = avatar.part_in(FcAvatars.SLOT_BODY)
	# Avatar documents written before the rename carry `arena_*` ids.
	return StringName(String(body).replace("arena_", "fc_"))


func _process(delta: float) -> void:
	_since += delta
	if _since < LOOK_SEC:
		return
	_since = 0.0
	look()


## One look at everybody's health; a drop since the last one is a grunt. Public so a suite can drive it.
# native-twin: GSSimCrowdLook.drops
func look() -> void:
	if game == null:
		return
	var rules: Object = game.get(&"hurt_rules")
	if not rules.voice:
		_health.clear()
		if _native != null:
			_native.call(&"forget")
		return
	var mine: Object = local_fn.call() if local_fn.is_valid() else null
	if _native != null:
		_look_native(rules, mine)
		return
	for player: Object in game.call(&"players"):
		var own := player == mine
		if player == null or player.get(&"health") == null or (not own and not rules.others):
			continue
		var id := int(player.get(&"player_id"))
		var now := float(player.health.health) if bool(player.call(&"is_alive")) else 0.0
		var before := float(_health.get(id, now))
		_health[id] = now
		if before - now >= maxf(rules.min_damage, 0.01):
			_grunt(player, before - now, now <= 0.0, own)


## [method look]'s loop in one gs-sim call; only a player who lost health comes back to the script.
# hot-script: visits only the players gs-sim says lost health
func _look_native(rules: Object, mine: Object) -> void:
	var people: Array = game.call(&"players")
	var drops: PackedFloat64Array = _native.call(&"drops", people, mine, rules.others, rules.min_damage)
	for at in range(0, drops.size(), CrowdLook.STRIDE):
		_grunt(people[int(drops[at])], drops[at + 1], drops[at + 2] > 0.0, drops[at + 3] > 0.0)


func _grunt(player: Object, amount: float, lethal: bool, own: bool) -> void:
	if game == null or presentation == null or player == null or lethal:
		return
	var rules: Object = game.get(&"hurt_rules")
	var audio: Object = presentation.get(&"audio")
	if audio == null or not rules.voice or rules.volume <= 0.0 or amount < rules.min_damage:
		return
	var voice: String = rules.voice_of(body_of(player))
	if not VOICES.has(voice):
		return
	var at: Vector3 = player.get(&"global_position") + Vector3(0.0, 1.5, 0.0)
	if not own and rules.hear_range > 0.0 and ear_fn.is_valid() and at.distance_to(ear_fn.call()) > rules.hear_range:
		return
	var id := int(player.get(&"player_id"))
	var msec := Time.get_ticks_msec()
	if msec - int(_last_msec.get(id, -1000000)) < rules.cooldown_ms:
		return
	_last_msec[id] = msec
	# A graze is quieter and a little higher than a heavy hit.
	var weight := clampf(amount / FULL_DAMAGE, 0.0, 1.0)
	var volume: float = lerpf(0.55, 1.0, weight) * rules.volume
	var pitch: float = lerpf(1.06, 0.95, weight) * rules.pitch
	if own:
		var _played: int = audio.call(&"play", sound_id(voice, true), volume, pitch)
	else:
		var _played: int = audio.call(&"play_at", sound_id(voice, false), at, volume, pitch)
