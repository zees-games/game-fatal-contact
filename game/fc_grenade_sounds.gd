extends RefCounted

## The grenade noises that are not the blast (assets/audio, made by tools/make_grenade_sounds.py): the spoon leaving,
## a knock and a roll by what is underneath, and ringing ears.

const FcPaths := preload("fc_paths.gd")

const PIN := &"nade_pin"
const RING := &"ear_ring"
const DIR := "res://assets/audio"
## Each surface's sound family; anything else is concrete.
const FAMILIES := {
	&"metal": &"metal", &"grate": &"metal", &"wood": &"wood", &"dirt": &"dirt", &"gravel": &"dirt", &"sand": &"dirt",
	&"grass": &"dirt", &"mud": &"dirt", &"snow": &"snow", &"carpet": &"snow",
}


## The sound of a knock on [param surface], or of rolling over it (snow swallows a roll: earth's).
static func id_of(surface: StringName, rolling: bool) -> StringName:
	var family: StringName = FAMILIES.get(surface, &"concrete")
	if rolling and family == &"snow":
		family = &"dirt"
	return StringName("nade_%s_%s" % ["roll" if rolling else "bounce", family])


## The incendiary's fire is heard while it burns (AwGrenadeFx). A cloud that came over the wire names no weapon, and
## only a fire asks, so the loop is registered under no name as well.
# hot-script: registration at load
static func register_fire() -> void:
	var loop: AudioStreamOggVorbis = load(String(FcPaths.rebase(DIR)).path_join("fire_loop.ogg")) as AudioStreamOggVorbis
	if loop == null:
		return
	loop.loop = true
	for id: StringName in [&"incendiary", &""]:
		AwGrenadeSound.set_fire_loop(id, loop)


static func sound_defs() -> Array[GSAudioDef]:
	var out: Array[GSAudioDef] = []
	for family: String in ["concrete", "metal", "wood", "dirt", "snow"]:
		out.append(_def("nade_bounce_%s" % family, 3, 8.0, 45.0, -2.0, 6))
		if family != "snow":
			out.append(_def("nade_roll_%s" % family, 2, 4.0, 22.0, -10.0, 4))
	out.append(_def(String(PIN), 1, 3.0, 18.0, -6.0, 3))
	var ring := _def(String(RING), 1, 1.0, 1.0, -8.0, 1)
	ring.kind = GSAudioDef.Kind.FLAT
	ring.pitch_min = 1.0
	ring.pitch_max = 1.0
	out.append(ring)
	return out


static func _def(id: String, takes: int, unit: float, far: float, gain: float, most: int) -> GSAudioDef:
	var def := GSAudioDef.new()
	def.id = StringName(id)
	def.kind = GSAudioDef.Kind.POSITIONAL_3D
	def.bus = &"SFX"
	def.unit_size = unit
	def.max_distance = far
	def.gain_db = gain
	def.max_concurrent = most
	def.priority = 55
	def.pitch_min = 0.93
	def.pitch_max = 1.07
	var variants := PackedStringArray()
	var dir: String = FcPaths.rebase(DIR)
	if takes == 1:
		variants.append(dir.path_join("%s.ogg" % id))
	else:
		for i in takes:
			variants.append(dir.path_join("%s_%d.ogg" % [id, i]))
	def.path = variants[0]
	def.variants = variants if takes > 1 else PackedStringArray()
	return def
