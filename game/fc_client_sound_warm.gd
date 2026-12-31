extends "fc_client_vars.gd"

## The client's first-use sound warm-up: the gun, impact, footstep and landing sounds loaded a class a frame under the
## loading cover's &"sounds" hold, then decoded a slice a frame. Split from fc_client_prewarm.gd, which extends it.

const FcLoadTimeline := preload("fc_load_timeline.gd")

## The sound warm-up's own share of a frame (ms) when `cl_warm_frame_ms` is not given: one gun class's files is about 25 ms of
## reads on staging02, so in practice a class a frame. All 185 files in one go were one 455-560 ms frame there.
const SOUND_WARM_MSEC := 8.0
## What [method _sounds_tick] still has to load: [kind, name] pairs, kind &"class" (a gun sound class, GSWeaponSound.warm),
## &"stock" (a stock weapon sound such as an impact, GSWeaponSound.warm_sounds) or &"id" (a footstep or landing id, GSAudioManager.warm).
var _sound_units: Array[Array] = []
## The weapon streams loaded so far (keyed by the stream, so a variant two classes share is decoded once), handed to the decoder at the end.
var _sound_streams: Dictionary = {}
var _sound_files := 0

## Loads and decodes a fight's first-use sounds (GSWeaponSound.warm: each gun class's fire, reload, dry, equip, far report and
## the impacts; GSAudioManager.warm: footsteps, landings), a class or id at a time within [constant SOUND_WARM_MSEC] a frame
## under the cover's &"sounds" hold; the decodes then run a slice a frame.
func _prewarm_sounds() -> void:
	_sound_units.clear()
	_sound_streams.clear()
	_sound_files = 0
	for sound_class: Variant in AwWeaponPack.SOUND_CLASSES.values():
		var unit: Array = [&"class", sound_class]
		if not _sound_units.has(unit):
			_sound_units.append(unit)
	# Impacts are picked by stock name (AwShotFx.SURFACE_IMPACTS): flesh, the generic one, and each surface's.
	var impacts: Array = [&"impact", &"impact_flesh"]
	impacts.append_array(AwShotFx.SURFACE_IMPACTS.values())
	for sound: Variant in impacts:
		_sound_units.append([&"stock", sound])
	var ids: Array = []
	for def in GSAudioStock.footstep_defs():
		ids.append(def.id)
	for def in GSAudioStock.gear_defs():
		ids.append(def.id)
	ids.append_array(GSAudioStock.LANDING_IDS)
	ids.append_array(GSAudioStock.WATER_IDS)
	# Every other sound the catalogue names (pickups, hit and kill sounds, announcers, interface): each loaded on its first play, 38 ms
	# inside a fight on staging (arena.audio at 30 s of the 31-bot bench). `cl_warm_all_sounds 0` keeps the steps, gear, water and landings only.
	var heard_now: Object = presentation.audio if presentation != null else null
	if heard_now != null and FcFrameProbe.launch_value("cl_warm_all_sounds") != "0" and heard_now.get(&"catalogue") != null:
		for id: Variant in (heard_now.get(&"catalogue") as Object).call(&"ids"):
			if not ids.has(id):
				ids.append(id)
	for id: Variant in ids:
		_sound_units.append([&"id", id])
	gate.hold(&"sounds", "Preparing sounds")
	if not get_tree().process_frame.is_connected(_sounds_tick):
		get_tree().process_frame.connect(_sounds_tick)

## One frame of [method _prewarm_sounds]: units until the frame's share is spent (always one), then, with none left, the decodes queued and the hold released.
func _sounds_tick() -> void:
	var began := Time.get_ticks_usec()
	var budget_usec := int(FcFrameProbe.warm_frame_ms(SOUND_WARM_MSEC) * 1000.0)
	var heard := presentation.audio if presentation != null else null
	while not _sound_units.is_empty():
		var unit: Array = _sound_units.pop_front()
		match unit[0]:
			&"class":
				for stream in GSWeaponSound.warm([unit[1]]):
					_sound_streams[stream] = true
			&"stock":
				for stream in GSWeaponSound.warm_sounds([unit[1]]):
					_sound_streams[stream] = true
			_:
				if heard != null:
					_sound_files += heard.warm([unit[1]])
		if budget_usec > 0 and Time.get_ticks_usec() - began >= budget_usec:
			break
	if not _sound_units.is_empty():
		return
	get_tree().process_frame.disconnect(_sounds_tick)
	var weapon_files := GSAudioSinkGodot.warm_streams(_sound_streams.keys())
	if heard != null and heard.has_method(&"prewarm_pool"):
		_sound_files += int(heard.call(&"prewarm_pool"))  # gs_audio 25; sink players made a few a frame, not lazily in the first fight
	FcLoadTimeline.mark("prewarm: %d sound files queued (%d weapon streams), last slice %d ms" % [_sound_files + weapon_files, _sound_streams.size(), (Time.get_ticks_usec() - began) / 1000])
	_sound_streams.clear()
	if gate != null:
		gate.release(&"sounds")
