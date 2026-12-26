extends RefCounted

const FcLadderMode := preload("../maps/fc_ladder_mode.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcSurfAhead := preload("fc_surf_ahead.gd")

## Which players are clear of every map volume this tick (cvar [code]fc_mechanics_native[/code]), asked of gs-sim's [code]GSSimVolumes[/code] once per batched loop or per player ([method mark_one]).
## A player marked clear skips the pushes, gravity, conveyors, ladders, water and pits in [method FcPlayerBuild.tick_post_head]; the reaches are generous ([constant SLACK]) and
## [method FcPlayerBuild._volumes_skip] refuses a body that outgrows them. Bit for bit with [method clear_of_script]: [code]headless_mechanics_native_parity[/code].

## The furthest a player may have moved from where the tick started and still take the skip, in metres.
const SLACK := 1.0
## How far below (and to each side of) a box's faces a tick start still counts as near it.
const BELOW := Vector3(3.0, 3.0, 3.0)
## How far above a box's faces a tick start still counts as near it (the hull's height and the swimmer's waist).
const ABOVE := Vector3(3.0, 5.0, 3.0)

## The kinds of volume [method kinds_near] tells apart, a bit each. BRUSH is a push, gravity or a conveyor.
const BRUSH := 1
const LADDER := 2
const WATER := 4
const PIT := 8
## Every kind: the script asks them all.
const ALL := -1
## What [method kinds_near] adds to a body's exact reach, in metres: far above a float32's error on any map.
const SLOP := 0.05
## How far over a box's top the feet still touch it.
const TOP := maxf(FcMapMechanics.TOUCH_BELOW, FcMapMechanics.STAND_TOLERANCE) + SLOP
## The FcMapMechanics methods the skip answers for: a map whose script has its own runs them for every player.
const HOOKS: PackedStringArray = ["simulate", "acts", "water_holds", "hull_at", "_pushes", "_displace", "_standing_on"]

## The FcMap methods it answers for, the same way.
const MAP_HOOKS: PackedStringArray = ["pit_at"]

var _native: Object = null
## What the set was built from: the map and its mechanics by instance id, then each list's size.
var _map_id := 0
var _mech_id := 0
var _pits := -1
var _pushes := -1
var _gravity := -1
var _conveyors := -1
var _water := -1
var _ladders := -1
## Whether the library tells the kinds apart (gs-sim API 77).
var _kinds := false
## Whether the library marks the players itself, the whole loop in one call.
var _marks := false
var _usable := false
var _boxes := 0
## Counts the builds of the set, and what [method on_batch] last told: the build, the batch by instance id, the gravity, the answer.
var _builds := 0
var _told_build := -1
var _told_batch := 0
var _told_gravity := 0.0
var _told := false
var _pair := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var _marked: Array = []
var _points := PackedVector3Array()


## Every box a map's mechanics or pits can act through.
static func boxes_of(map: Object) -> Array[AABB]:
	var out: Array[AABB] = []
	var mech: Object = map.mechanics
	if mech != null:
		for list: Array in [mech.pushes, mech.gravity, mech.conveyors]:
			for entry: Dictionary in list:
				out.append(entry["box"])
		out.append_array(mech.water)
		out.append_array(mech.ladders)
	for pit: Dictionary in map.pits:
		out.append(pit["box"])
	return out


## The kind of each box of [method boxes_of], in its order.
static func bits_of(map: Object) -> PackedInt64Array:
	var out := PackedInt64Array()
	var mech: Object = map.mechanics
	if mech != null:
		out.resize(mech.pushes.size() + mech.gravity.size() + mech.conveyors.size())
		out.fill(BRUSH)
		for i in range(mech.water.size()):
			out.append(WATER)
		for i in range(mech.ladders.size()):
			out.append(LADDER)
	for i in range(map.pits.size()):
		out.append(PIT)
	return out


## The script's answer, for the parity suite: 1 where [param point] is clear of every box grown by
## [param below] under its low corner and [param above] over its high one (a face counts as near), else 0.
## A point that is not finite is never clear. Boxes of negative size are read as their [method AABB.abs].
static func clear_of_script(boxes: Array[AABB], points: PackedVector3Array, below: Vector3, above: Vector3) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(points.size())
	for i in range(points.size()):
		var p := points[i]
		var clear := p.is_finite()
		if clear:
			for raw in boxes:
				var b := raw.abs()
				var lo := b.position - below
				var hi := b.end + above
				if p.x >= lo.x and p.x <= hi.x and p.y >= lo.y and p.y <= hi.y and p.z >= lo.z and p.z <= hi.z:
					clear = false
					break
		out[i] = 1 if clear else 0
	return out


## Marks this tick's batched players ([param rows] other than -1) whose tick start is clear: their
## [code]_volumes_clear_tick[/code] becomes [param tick]. Without a map, or without the library on a map with volumes, marks nobody.
func mark(tick: int, ids: Variant, players: Dictionary, rows: PackedInt32Array) -> void:
	var first := 0
	while first < rows.size() and rows[first] == -1:
		first += 1
	if first >= ids.size() or first >= rows.size():
		return
	var ready := _ready_for(players[ids[first]]._map)
	if _marks:
		_native.mark(tick, ids, players, rows, ready, BELOW, ABOVE)
		return
	_mark_script(tick, ids, players, rows, ready)


# native-twin: GSSimVolumes.mark
func _mark_script(tick: int, ids: Variant, players: Dictionary, rows: PackedInt32Array, ready: bool) -> void:
	_marked.clear()
	_points.clear()
	for i in range(ids.size()):
		if rows[i] == -1:
			continue
		var player: Object = players[ids[i]]
		player._volumes_asked_tick = tick
		_marked.append(player)
		_points.append(player._tick_start)
	if not ready:
		return
	if _boxes == 0:
		for player: Object in _marked:
			player._volumes_clear_tick = tick
		return
	var clear: PackedByteArray = _native.clear_of(_points, BELOW, ABOVE)
	for k in range(_marked.size()):
		if clear[k] == 1:
			_marked[k]._volumes_clear_tick = tick


## [method mark] for a call that tests the points itself (FcPlayerPass.run_states): whether players on [param map] can be
## marked at all; [method volumes] is then what to test against.
func can_mark(map: Object) -> bool:
	return _ready_for(map)


## The volume set of the map [method can_mark] was last asked about; null when it has none, so every player is clear.
func volumes() -> Object:
	return _native if _boxes > 0 else null


## Counts up whenever the volumes of [method volumes] are read again: what was told of them is stale.
func builds() -> int:
	return _builds


## Whether [param batch] runs the pushes, gravity volumes and conveyors of the map [method can_mark] was last asked about,
## for players of [param gravity]. Told once a map, batch and gravity; false without a volume or in an older gs-sim.
# native-twin: GSSimMotorBatch.set_places
func on_batch(batch: GSFpsMotorBatch, map: FcMap, gravity: float) -> bool:
	var native: Object = batch.native()
	if native == null or map.mechanics == null or _boxes == 0 or not _kinds:
		return false
	var id := native.get_instance_id()
	if id != _told_batch or _builds != _told_build or gravity != _told_gravity:
		_told_batch = id
		_told_build = _builds
		_told_gravity = gravity
		var none := PackedFloat64Array()
		var rows := FcSurfAhead.places(map.mechanics, gravity)
		_told = native.set_places(rows[0], rows[1], rows[2], rows[3], none, none, none)
	return _told


## The one-by-one loop's question, after [param player]'s motor ran: clear when both its tick start and where
## the motor left it are clear (its [code]_volumes_clear_tick[/code] becomes [param tick]).
# native-twin: GSSimVolumes.mark_one
func mark_one(tick: int, player: Object) -> void:
	player._volumes_asked_tick = tick
	if not _ready_for(player._map):
		return
	if _marks:
		_native.mark_one(tick, player, BELOW, ABOVE)
		return
	if _boxes > 0:
		if _kinds:
			if _native.near_bits(player._tick_start, BELOW, ABOVE) != 0 \
					or _native.near_bits(player.controller.state.position, BELOW, ABOVE) != 0:
				return
		else:
			_pair[0] = player._tick_start
			_pair[1] = player.controller.state.position
			var clear: PackedByteArray = _native.clear_of(_pair, BELOW, ABOVE)
			if clear[0] == 0 or clear[1] == 0:
				return
	player._volumes_clear_tick = tick


## Kinds of volume [param player] can touch this tick, when [method mark] left it near one: its hull
## from [param start] to now. A bit of 0 changes nothing; [constant ALL] where the library cannot tell.
# native-twin: GSSimVolumes.near_bits
func kinds_near(player: Object, start: Vector3) -> int:
	if not _ready_for(player._map) or (_boxes > 0 and not _kinds):
		return ALL
	var ladder: GSFpsMoveMode = player.ladder
	var swim: GSFpsSwimMode = player.swim
	if ladder.get_script() != FcLadderMode or swim.get_script() != GSFpsSwimMode:
		return ALL
	var bits := 0
	if _boxes > 0:
		var t: GSFpsTunables = player.controller.motor.tunables
		var feet: Vector3 = player.controller.state.position
		var side := t.radius + maxf(player.ladder.reach, 0.0) + SLOP
		var up := maxf(maxf(t.stand_height, t.crouch_height), maxf(swim.waist, FcMap.PIT_BODY)) + SLOP
		var below := Vector3(side, up, side)
		var above := Vector3(side, TOP, side)
		bits = _native.near_bits(feet, below, above)
		if start != feet:
			bits |= _native.near_bits(start, below, above)
	if player.mechanics_verify:
		_verify_kinds(player, bits, start)
	return bits


## For the parity suite: each kind [param kinds] leaves out, run on the state anyway, must change nothing. The player looks up its own pit.
# hot-script: runs only under the parity suite's mechanics_verify
func _verify_kinds(player: Object, kinds: int, start: Vector3) -> void:
	var motor: GSFpsMotor = player.controller.motor
	var state: GSFpsState = player.controller.state
	var position := state.position
	var velocity := state.velocity
	var mode := state.mode
	player.kinds_checked += 1
	if kinds & BRUSH == 0:
		player._map.mechanics.simulate(motor, state, start, 1.0 / 64.0)
	if kinds & LADDER == 0 and not player.ladder.volumes.is_empty():
		player.ladder.update(motor, state)
	if kinds & WATER == 0 and not player.swim.volumes.is_empty():
		player.swim.update(motor, state)
	if state.position != position or state.velocity != velocity or state.mode != mode:
		player.mechanics_misses += 1


## Whether the volume set is the one of [param map] and what it holds now. Asked per player per tick: compares, allocates nothing.
func _ready_for(map: Object) -> bool:
	if map == null:
		return false
	var mech: Object = map.mechanics
	if map.get_instance_id() != _map_id or map.pits.size() != _pits:
		return _build(map)
	if mech == null:
		return _usable if _mech_id == 0 else _build(map)
	if mech.get_instance_id() != _mech_id or mech.pushes.size() != _pushes or mech.gravity.size() != _gravity \
			or mech.conveyors.size() != _conveyors or mech.water.size() != _water or mech.ladders.size() != _ladders:
		return _build(map)
	return _usable


## Builds the volume set when the map (or what it holds) changed; false when the skip cannot be used.
## Built-in maps count too: no pits, so their players are all clear and take [method FcPlayerBuild._post_head_fast].
# hot-script: once per map, or when a map's volume list changes size
func _build(map: Object) -> bool:
	var mech: Object = map.mechanics
	_map_id = map.get_instance_id()
	_pits = map.pits.size()
	_mech_id = 0
	if mech != null:
		_mech_id = mech.get_instance_id()
		_pushes = mech.pushes.size()
		_gravity = mech.gravity.size()
		_conveyors = mech.conveyors.size()
		_water = mech.water.size()
		_ladders = mech.ladders.size()
	var boxes := boxes_of(map)
	_boxes = boxes.size()
	_builds += 1
	# A map's own mechanics script may act away from any box: nobody is marked, so it runs for everyone.
	if GSNativeHooks.overridden(map, FcMap, MAP_HOOKS, "map_pits") \
			or (mech != null and GSNativeHooks.overridden(mech, FcMapMechanics, HOOKS, "map_mechanics")):
		_usable = false
		return false
	# No volumes: nothing to ask, so no library needed. Otherwise without gs-sim's volumes module nobody is marked.
	_usable = _boxes == 0 or GSSim.has(&"volumes")
	if _usable and GSSim.has(&"volumes"):
		if _native == null:
			_native = ClassDB.instantiate(&"GSSimVolumes")
			_kinds = _native.has_method(&"near_bits")
			_marks = _native.has_method(&"mark")
			if not _kinds and _boxes > 0:
				FcNativePhases.warn_lacks("fc_mechanics_native", "GSSimVolumes.near_bits")
		_native.clear()
		if _kinds:
			var bits := bits_of(map)
			for i in range(_boxes):
				_native.add_masked(boxes[i], bits[i])
		else:
			_native.add_boxes(boxes)
	return _usable
