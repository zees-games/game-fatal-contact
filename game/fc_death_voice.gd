extends RefCounted
## The dying cry of a body going down: chosen by how it falls, pitched by who it is, heard from
## where it stands. Recordings: docs/client.md, footsteps and the bed. A death event, never a per-frame cost.

const Paths := preload("fc_paths.gd")

const LONG := &"death_long"
const MID := &"death_mid"
const SHORT := &"death_short"
## Id to [variant count, gain in dB, how far it carries in metres].
const ROWS := {
	LONG: [3, -5.0, 42.0],
	MID: [4, -6.0, 38.0],
	SHORT: [4, -8.0, 28.0],
}


static func add_to(c: GSAudioCatalogue) -> void:
	var dir: String = Paths.rebase("res://assets/audio")
	for id: StringName in ROWS:
		var row: Array = ROWS[id]
		var variants := PackedStringArray()
		for i in int(row[0]):
			variants.append(dir.path_join("%s_%d.ogg" % [id, i]))
		var cry := GSAudioDef.new()
		cry.id = id
		cry.path = variants[0]
		cry.variants = variants
		cry.kind = GSAudioDef.Kind.POSITIONAL_3D
		cry.bus = &"SFX"
		cry.gain_db = row[1]
		cry.pitch_min = 0.97
		cry.pitch_max = 1.03
		cry.max_distance = row[2]
		cry.max_concurrent = 4
		cry.priority = 60
		c.add(cry)


## The cry that fits the fall: thrown back is long, shot in the head or folding up is cut short.
static func id_for(death: GSPlayerDeath) -> StringName:
	if death.headshot or death.reaction == GSPlayerDeathReactions.CRUMPLE \
			or death.reaction == GSPlayerDeathReactions.HEADSHOT_LAUNCH:
		return SHORT
	return LONG if death.reaction == GSPlayerDeathReactions.POWER_LAUNCH else MID


## [param body_at] is the victim's feet. The same player keeps the same voice all match.
static func cry(presentation: Object, body_at: Vector3, victim_id: int, death: GSPlayerDeath) -> void:
	var audio: GSAudioManager = presentation.get(&"audio") if presentation != null else null
	if audio == null:
		return
	var voice := 0.9 + 0.03 * float(posmod(victim_id * 7, 7))
	var _played := audio.play_at(id_for(death), body_at + Vector3.UP * 1.5, 1.0, voice)
