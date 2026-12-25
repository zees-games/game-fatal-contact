extends "vehicle_play.gd"

## The vehicle_play match, listened to: every vehicle sound is moved onto its own probe bus and the bus
## peaks are read while the game plays it, then the volume settings are turned down and measured again.
## Headless (the dummy audio driver mixes): `godot --headless --path . --script tools/vehicle_sound.gd --
## --map omaha-v2`. Prints a `SOUND vehicle key how count peak_db` line per sound in the pack; `how` is
## `match` when the game set it off itself and `direct` when this harness had to call it.

const HEARD_DB := -45.0
const VIEW_NODE := "VehicleView"
const BESIDE := Vector3(8.0, 3.0, 6.0)

## "tank/cannon" -> loudest peak on its probe bus, in dB.
var _peaks: Dictionary = {}
## "tank/cannon" -> most plays counted by one audio node.
var _counts: Dictionary = {}
var _direct: Dictionary = {}
var _cab: Dictionary = {}
var _tapping := true
## The listening camera stays beside this while a sound is played by hand: a jet may still be rolling.
var _follow: Node3D = null


func _initialize() -> void:
	process_frame.connect(_probe_frame)
	super._initialize()


## Once a frame, off the tree's signal: a measuring tool's probes, not game code.
func _probe_frame() -> void:
	if is_instance_valid(_follow):
		_cam.global_position = _follow.global_position + BESIDE
		_cam.look_at(_follow.global_position, Vector3.UP)
	if client == null or not _tapping:
		return
	var view: Node = client.get_node_or_null(VIEW_NODE)
	if view == null:
		return
	var known: Dictionary = view.get("_known")
	for record: Dictionary in known.values():
		if not is_instance_valid(record.audio):
			continue
		var audio: Node3D = record.audio
		var id := String(audio.get_parent().get_meta(&"sound_id", &""))
		if id.is_empty():
			id = _id_of(audio.get_parent())
			audio.get_parent().set_meta(&"sound_id", id)
		var played: Dictionary = audio.get("played")
		for key: StringName in played:
			var name := "%s/%s" % [id, key]
			_counts[name] = maxi(_counts.get(name, 0), played[key])
		for child: Node in audio.get_children():
			var player := child as AudioStreamPlayer3D
			if player != null and player.has_meta(&"key"):
				_tap(player, "%s/%s" % [id, player.get_meta(&"key")])
	for child: Node in view.get_children():
		var bang := child.get_node_or_null("Bang") as AudioStreamPlayer3D
		if bang != null and bang.stream != null:
			var file := bang.stream.resource_path.get_file().get_basename()
			_counts["any/" + file] = 1
			_tap(bang, "any/" + file)
	for i in AudioServer.bus_count:
		var bus := AudioServer.get_bus_name(i)
		if bus.begins_with("P:"):
			var name := bus.substr(2)
			_peaks[name] = maxf(_peaks.get(name, -200.0), _peak(i))


## The pack's sound keys: `meta.audio` also holds numbers, such as `top_speed_mps`.
func _sounds_of(v: Object) -> Array:
	var audio: Dictionary = v.def.meta.get("audio", {})
	return audio.keys().filter(func(key: String) -> bool: return audio[key] is String)


func _id_of(node: Node) -> String:
	for v: Object in veh.all_vehicles():
		if v.node == node:
			return String(v.def.id)
	return ""


func _tap(player: AudioStreamPlayer3D, name: String) -> void:
	var probe := StringName("P:" + name)
	if player.bus == &"VehicleCab":
		_cab[name] = true
	if player.bus == probe:
		return
	if AudioServer.get_bus_index(probe) < 0:
		var at := AudioServer.bus_count
		AudioServer.bus_count = at + 1
		AudioServer.set_bus_name(at, probe)
		AudioServer.set_bus_send(at, &"SFX")
	player.bus = probe


static func _peak(bus: int) -> float:
	return maxf(AudioServer.get_bus_peak_volume_left_db(bus, 0), AudioServer.get_bus_peak_volume_right_db(bus, 0))


## Nothing is drawn headless, so nothing is grabbed.
func _grab(_name: String) -> void:
	await process_frame
	await process_frame


func _bots_phase() -> void:
	await super._bots_phase()
	game.vehicles.pads.set_enabled(false)
	await _wait(0.5)
	game.vehicles.pads.set_enabled(true)
	await _wait(3.0)
	for id: String in IDS:
		await _extras(id)
	await _volumes()
	await _uncalled()
	_report()


## Aboard: the horn, a hit on the hull, and each gun run dry for its reload.
func _extras(id: String) -> void:
	var v: Object = await _board(id)
	if v == null:
		return
	me.health.invulnerable = true
	await _wait(2.0)
	await _event(FcBindings.VEHICLE_HORN)
	await _wait(1.0)
	veh.hurt(v, 15.0, 999999, &"sound_check")
	await _wait(0.8)
	var seats: int = v.def.seats.size()
	for i in seats:
		var seat := _seat_of(v)
		var mounts: Object = veh.mounts.get(v.instance_id)
		var declared: Array = v.def.meta.get("mounts", [])
		for m in declared.size():
			if str(declared[m].get("seat", "")) != seat:
				continue
			var rounds: PackedInt32Array = mounts.get("_ammo")
			rounds[m] = mini(rounds[m], 2)
			mounts.set("_ammo", rounds)
		for action: StringName in [FcBindings.FIRE, FcBindings.AIM]:
			await _press([action], 1.5)
		if seats > 1:
			await _event(FcBindings.VEHICLE_SEAT)
			await _wait(0.6)
	for i in 40:
		if v.speed() <= v.def.tuning().max_exit_speed:
			break
		await _wait(0.25)
	await _event(FcBindings.VEHICLE)
	await _wait(2.5)


## The loudest SFX and Master peaks over a second and a half.
func _listen() -> Vector2:
	var sfx := AudioServer.get_bus_index(&"SFX")
	var best := Vector2(-200.0, -200.0)
	await _wait(0.6)
	for i in 30:
		await _wait(0.05)
		best.x = maxf(best.x, _peak(sfx))
		best.y = maxf(best.y, _peak(0))
	return best


func _volumes() -> void:
	_tapping = false
	var v: Object = await _board("tank")
	if v == null:
		return
	# Back from the probes to the bus the settings turn.
	var record: Dictionary = client.get_node(VIEW_NODE).get("_known")[v.instance_id]
	for child: Node in record.audio.get_children():
		if child is AudioStreamPlayer3D:
			child.bus = &"SFX"
	await _wait(2.0)
	var settings: Object = client.presentation.settings
	var sfx := AudioServer.get_bus_index(&"SFX")
	var heard: Array = []
	for pair: Array in [[1.0, 0.8], [0.25, 0.8], [0.0, 0.8], [1.0, 0.2], [1.0, 0.0]]:
		settings.set_value(&"sfx_volume", pair[0])
		settings.set_value(&"master_volume", pair[1])
		var got: Vector2 = await _listen()
		heard.append(got)
		print("VOLUME sfx %.2f master %.2f: bus SFX %.1f dB mute %s, peaks SFX %.1f Master %.1f" % [pair[0], pair[1],
			AudioServer.get_bus_volume_db(sfx), AudioServer.is_bus_mute(sfx), got.x, got.y])
	_check(heard[1].x < heard[0].x - 6.0, "sfx_volume 0.25 lowers the SFX bus")
	_check(heard[2].y < HEARD_DB, "sfx_volume 0 silences the vehicle")
	_check(heard[3].y < heard[0].y - 6.0, "master_volume 0.2 lowers the Master bus")
	_check(heard[4].y < HEARD_DB or AudioServer.is_bus_mute(0), "master_volume 0 silences")
	settings.set_value(&"sfx_volume", 1.0)
	settings.set_value(&"master_volume", 0.8)
	await _event(FcBindings.VEHICLE)
	await _wait(1.0)
	_tapping = true


## Whatever the match did not set off is played from a vehicle 10 m away, to hear the file at least.
func _uncalled() -> void:
	var view: Node = client.get_node(VIEW_NODE)
	for id: String in IDS:
		var v := _vehicle(id)
		if v == null:
			continue
		var record: Dictionary = view.get("_known")[v.instance_id]
		for key: String in _sounds_of(v):
			var name := "%s/%s" % [id, key]
			if key == "explosion" or _peaks.get(name, -200.0) > HEARD_DB:
				continue
			_follow = record.audio
			_cam.global_position = _follow.global_position + BESIDE
			_hold = true
			_cam.current = true
			await _wait(0.2)
			record.audio.play(key)
			await _wait(1.5)
			_hold = false
			_follow = null
			_direct[name] = true
	me.camera.current = true


func _report() -> void:
	var silent: Array = []
	var seen := {}
	for v: Object in veh.all_vehicles():
		var id := String(v.def.id)
		if seen.has(id):
			continue
		seen[id] = true
		for key: String in _sounds_of(v):
			var name := ("any/" + str(v.def.meta.audio[key]).get_file().get_basename()) if key == "explosion" else "%s/%s" % [id, key]
			var peak: float = _peaks.get(name, -200.0)
			var how := "direct" if _direct.has(name) else "match"
			print("SOUND %s %s %s count %d peak %.1f%s" % [id, key, how, _counts.get(name, 0), peak,
				" cab" if _cab.has(name) else ""])
			if peak <= HEARD_DB:
				silent.append("%s/%s" % [id, key])
	var loudest := -200.0
	for name: String in _peaks:
		loudest = maxf(loudest, _peaks[name])
	_check(silent.is_empty(), "every pack sound audible above %.0f dB, silent: %s" % [HEARD_DB, silent])
	_check(loudest < 3.0, "no probe bus above +3 dB (loudest %.1f)" % loudest)
