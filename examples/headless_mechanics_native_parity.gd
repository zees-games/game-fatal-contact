extends "imported_base.gd"

## The map-volume skip (cvar `fc_mechanics_native`): gs-sim's `GSSimVolumes.clear_of` matches this suite's own slow test
## byte for byte over seeded boxes and points, and on a converted map running the volumes (`GSSimMapPlaces.visit`) on a
## player marked clear changes nothing and finds no pit.

const FcMode := preload("../game/fc_mode.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcRustTick := preload("../game/fc_rust_tick.gd")
const FcHullGrid := preload("../game/fc_hull_grid.gd")
const FcVolumePrefilter := preload("../game/fc_volume_prefilter.gd")

const POINTS := 20000
const SEED := 4243
const MAPS: Array[StringName] = [&"crackhouse", &"cp-orange-x3"]
## At least FcHullGrid.MIN_PLAYERS (the batched loop marks them all in one call) ...
const PLAYERS := 14
## ... and below it: batched too when gs-sim runs the player loop (the default), else one by one, tick start and end.
const FEW_PLAYERS := 6
const ROUNDS := 120
const TICKS_PER_ROUND := 6


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("FC — map volume skip: native and the slow test agree, and a skipped tick changes nothing")
	var native := GSSim.has(&"volumes")
	if not native:
		print("gs-sim has no volumes module: nothing native is checked")
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var boxes: Array[AABB] = []
	for i in 40:
		var at := Vector3(rng.randf_range(-50, 50), rng.randf_range(-10, 10), rng.randf_range(-50, 50))
		var size := Vector3(rng.randf_range(-4, 6), rng.randf_range(-2, 4), rng.randf_range(-4, 6))
		boxes.append(AABB(at, size))
	var points := PackedVector3Array()
	for i in POINTS:
		points.append(_point(rng, boxes))
	var want := _clear_of(boxes, points)
	var clear := want.count(1)
	print("  %d points, %d clear" % [POINTS, clear])
	_check(clear > POINTS / 10 and clear < POINTS - POINTS / 10, "the seeded points are both clear and near", "%d" % clear)
	var checks := 1
	if native:
		var vol: Object = ClassDB.instantiate(&"GSSimVolumes")
		vol.add_boxes(boxes)
		var got: PackedByteArray = vol.clear_of(points, FcVolumePrefilter.BELOW, FcVolumePrefilter.ABOVE)
		var diff := 0
		var first := ""
		for i in POINTS:
			if got[i] != want[i]:
				diff += 1
				if first == "":
					first = "%s native %d script %d" % [points[i], got[i], want[i]]
		_check(diff == 0, "native clear flags equal the script's, point for point", "%d differ; %s" % [diff, first])
		vol.clear()
		_check(vol.count() == 0 and vol.clear_of(points.slice(0, 8), Vector3.ZERO, Vector3.ZERO).count(1) == 8,
				"a cleared set finds everything clear")
		checks += 2
		if vol.has_method(&"mark"):
			vol.add_boxes(boxes)
			_check_mark(vol, points, want)
			checks += 1
		for id in MAPS:
			if FcImportedMaps.has(id):
				checks += await _verify_map(id, rng, PLAYERS)
				var loop_was := FcRustTick.enabled
				FcRustTick.enabled = false
				checks += await _verify_map(id, rng, FEW_PLAYERS)
				FcRustTick.enabled = loop_was
				checks += await _verify_map(id, rng, FEW_PLAYERS)
			else:
				print("absent here: %s" % id)
	_report(checks)


## What [method FcVolumePrefilter.mark] reads and writes on a player.
class Marked:
	var _tick_start := Vector3.ZERO
	var _volumes_asked_tick := -1
	var _volumes_clear_tick := -1


## `mark` over a crowd: a player with a row is asked, and marked where the script says its tick start is clear.
func _check_mark(vol: Object, points: PackedVector3Array, want: PackedByteArray) -> void:
	var players: Dictionary[int, Marked] = {}
	var ids := PackedInt32Array()
	var rows := PackedInt32Array()
	for i in 2000:
		var player := Marked.new()
		player._tick_start = points[i]
		players[1000 - i] = player
		ids.append(1000 - i)
		rows.append(-1 if i % 7 == 0 else i)
	vol.mark(5, ids, players, rows, true, FcVolumePrefilter.BELOW, FcVolumePrefilter.ABOVE)
	var diff := 0
	for i in 2000:
		var asked := 5 if i % 7 != 0 else -1
		var clear := 5 if i % 7 != 0 and want[i] == 1 else -1
		diff += int(players[ids[i]]._volumes_asked_tick != asked or players[ids[i]]._volumes_clear_tick != clear)
	_check(diff == 0, "a native mark asks and marks the players the script would", "%d differ" % diff)


## 1 for each point that is finite and outside every box grown by the prefilter's reaches; a face counts as near.
func _clear_of(boxes: Array[AABB], points: PackedVector3Array) -> PackedByteArray:
	var out := PackedByteArray()
	for p in points:
		var clear := p.is_finite()
		for raw in boxes:
			var b := raw.abs()
			var lo := b.position - FcVolumePrefilter.BELOW
			var hi := b.end + FcVolumePrefilter.ABOVE
			if p.x >= lo.x and p.y >= lo.y and p.z >= lo.z and p.x <= hi.x and p.y <= hi.y and p.z <= hi.z:
				clear = false
		out.append(int(clear))
	return out


## A point near a box (on a grown face, one step either side of it, inside), far from all, or not finite.
func _point(rng: RandomNumberGenerator, boxes: Array[AABB]) -> Vector3:
	var roll := rng.randf()
	if roll < 0.01:
		return Vector3(NAN, 0.0, 0.0) if rng.randf() < 0.5 else Vector3(INF, 1.0, 2.0)
	if roll < 0.3:
		return Vector3(rng.randf_range(-70, 70), rng.randf_range(-20, 20), rng.randf_range(-70, 70))
	var b := boxes[rng.randi() % boxes.size()].abs()
	var lo := b.position - FcVolumePrefilter.BELOW
	var hi := b.end + FcVolumePrefilter.ABOVE
	var p := Vector3(rng.randf_range(lo.x - 1, hi.x + 1), rng.randf_range(lo.y - 1, hi.y + 1), rng.randf_range(lo.z - 1, hi.z + 1))
	if roll < 0.7:
		var axis := rng.randi() % 3
		var face := lo[axis] if rng.randf() < 0.5 else hi[axis]
		var step := rng.randi() % 3 - 1
		p[axis] = face if step == 0 else (nextafter(face, INF) if step > 0 else nextafter(face, -INF))
	return p


static func nextafter(x: float, toward: float) -> float:
	var bytes := PackedFloat64Array([x]).to_byte_array()
	var bits := bytes.decode_s64(0)
	bits += 1 if (toward > x) == (x >= 0.0) else -1
	bytes.encode_s64(0, bits)
	return bytes.decode_double(0)


## Players dropped at seeded spots near and away from a converted map's volumes; every round the volumes run once more on
## each player its tick marked clear, and must leave its position, velocity and mode alone and find no pit.
func _verify_map(id: StringName, rng: RandomNumberGenerator, count: int) -> int:
	_game = FcGame.new()
	_game.tick_rate = 64
	_game.headless = true
	_game.is_authority = true
	_game.register_service = false
	_game.mode = FcMode.free_for_all(10)
	add_child(_game)
	var res := _game.setup(FcMap.by_id(id))
	_check(res.ok, "%s: setup succeeds" % id)
	var boxes := FcVolumePrefilter.boxes_of(_game.map)
	for i in count:
		_game.add_player(10 + i, "p%d" % i)
		_game.respawn_player(10 + i)
	var rows_before := FcHullGrid.batch_rows
	var skips_before := FcPlayer.mechanics_skips
	var checked := 0
	var misses := 0
	var bounds := AABB()
	for b in boxes:
		bounds = b.abs() if bounds.size == Vector3.ZERO else bounds.merge(b.abs())
	bounds = bounds.grow(20.0)
	for r in ROUNDS:
		for i in count:
			var player := _game.player_for(10 + i)
			if player == null:
				_game.respawn_player(10 + i)
				continue
			var at := bounds.position + Vector3(rng.randf(), rng.randf(), rng.randf()) * bounds.size
			if rng.randf() < 0.6 and not boxes.is_empty():
				var b := boxes[rng.randi() % boxes.size()].abs()
				var reach := FcVolumePrefilter.ABOVE + Vector3.ONE * 2.0
				at = b.get_center() + Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) \
						* (b.size * 0.5 + reach)
			player.controller.teleport(at, rng.randf_range(-180, 180), 0.0)
		await _ticks(TICKS_PER_ROUND)
		for i in count:
			var player := _game.player_for(10 + i)
			# Marked on the last tick it was asked about; never marked is -1 on both.
			if player == null or player._volumes_clear_tick < 0 or player._volumes_clear_tick != player._volumes_asked_tick \
					or not player._volumes_skip(player._volumes_clear_tick, player._tick_start):
				continue
			var state := player.controller.state
			var before := [state.position, state.velocity, state.mode]
			var out: PackedFloat64Array = _game._volume_pre.visit(player, player._tick_start, 1.0 / 64.0)
			checked += 1
			# A map without a volume has nothing to run and answers nothing.
			var answered := out.is_empty() if boxes.is_empty() else not out.is_empty() and int(out[1]) < 0
			misses += int(not answered or [state.position, state.velocity, state.mode] != before)
	var skips := FcPlayer.mechanics_skips - skips_before
	var rows := FcHullGrid.batch_rows - rows_before
	var batched := count >= FcHullGrid.MIN_PLAYERS or FcRustTick.enabled
	var lane := "batched" if batched else "one by one"
	print("  %s, %d players: %d boxes, %d batched rows, %d skips, %d clear players visited, %d changed" % [id, count,
			boxes.size(), rows, skips, checked, misses])
	if batched:
		_check(rows > 0, "%s: the batched tick ran (it marks the clear players)" % id, "%d rows" % rows)
	else:
		_check(rows == 0, "%s, %d players: the one-by-one tick ran" % [id, count], "%d rows" % rows)
	if batched:
		_check(checked > ROUNDS, "%s (%s): players were marked clear" % [id, lane], "%d" % checked)
	else:
		_check(checked == 0 and skips == 0, "%s (%s): nobody is marked, everyone's volumes run" % [id, lane], "%d, %d skips" % [checked, skips])
	_check(misses == 0, "%s (%s): the volumes change no clear player" % [id, lane], "%d of %d" % [misses, checked])
	_game.queue_free()
	_game = null
	await get_tree().physics_frame
	return 4
