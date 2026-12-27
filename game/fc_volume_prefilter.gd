extends RefCounted

const FcLadderMode := preload("../maps/fc_ladder_mode.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcMapVisit := preload("../maps/fc_map_visit.gd")
const FcSurfAhead := preload("fc_surf_ahead.gd")

## What a map's volumes mean for the players this tick (cvar [code]fc_mechanics_native[/code]): gs-sim's [code]GSSimVolumes[/code] marks the
## batched players clear of every one ([method mark]), and [method visit] runs them on a player the server's native turn left over, or
## the client's own. A player marked clear skips them in [method FcPlayerSim._post_head]; the reaches are generous ([constant SLACK]) and
## [method FcPlayerBuild._volumes_skip] refuses a body that outgrows them. Held by [code]headless_mechanics_native_parity[/code].

## The furthest a player may have moved from where the tick started and still take the skip, in metres.
const SLACK := 1.0
## How far below (and to each side of) a box's faces a tick start still counts as near it.
const BELOW := Vector3(3.0, 3.0, 3.0)
## How far above a box's faces a tick start still counts as near it (the hull's height and the swimmer's waist).
const ABOVE := Vector3(3.0, 5.0, 3.0)

## The kinds of volume gs-sim's turn tells apart, a bit each. BRUSH is a push, gravity or a conveyor.
const BRUSH := 1
const LADDER := 2
const WATER := 4
const PIT := 8
## What gs-sim's turn adds to a body's exact reach, in metres: far above a float32's error on any map.
const SLOP := 0.05
## How far over a box's top the feet still touch it.
const TOP := maxf(FcMapMechanics.TOUCH_BELOW, FcMapMechanics.STAND_TOLERANCE) + SLOP
## The FcMapMechanics methods the skip answers for: a map whose script has its own runs them for every player.
const HOOKS: PackedStringArray = ["simulate", "acts", "hull_at"]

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
## The map's own script answers for its mechanics, or for its pits ([constant HOOKS], [constant MAP_HOOKS]).
var _own_mech := false
var _own_pits := false
var _usable := false
var _boxes := 0
## Counts the builds of the set, and what [method on_batch] last told: the build, the batch by instance id, the gravity, the answer.
var _builds := 0
var _told_build := -1
var _told_batch := 0
var _told_gravity := 0.0
var _told := false
## [method visit]'s gs-sim call, and what its rows were told from: the build, gravity, ladder reach, waist, and stock modes or not.
var _visit := FcMapVisit.new()
var _visit_build := -1
var _visit_rules := Vector3.ZERO
var _visit_stock := false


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


## Marks this tick's batched players ([param rows] other than -1) whose tick start is clear: their
## [code]_volumes_clear_tick[/code] becomes [param tick]. Without a map, or without the library on a map with volumes, marks nobody.
func mark(tick: int, ids: Variant, players: Dictionary, rows: PackedInt32Array) -> void:
	var first := 0
	while first < rows.size() and rows[first] == -1:
		first += 1
	if first >= ids.size() or first >= rows.size():
		return
	var ready := _ready_for(players[ids[first]]._map)
	if _native != null:
		_native.mark(tick, ids, players, rows, ready, BELOW, ABOVE)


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
	if native == null or map.mechanics == null or _boxes == 0:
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


## Runs the map's volumes on [param player], whose motor just moved it from [param start]: [method FcMapVisit.visit]'s answer.
## A map's or mod's own mechanics, ladder or swim script runs itself, around the rest.
# native-twin: GSSimMapPlaces.visit
func visit(player: Object, start: Vector3, delta: float) -> PackedFloat64Array:
	var map: FcMap = player._map
	_ready_for(map)
	if _boxes == 0 and not _own_mech:
		return FcMapVisit.no_answer
	var motor: GSFpsMotor = player.controller.motor
	var state: GSFpsState = player.controller.state
	var ladder: FcLadderMode = player.ladder
	var swim: GSFpsSwimMode = player.swim
	var stock: bool = ladder.get_script() == FcLadderMode and swim.get_script() == GSFpsSwimMode
	var rules := Vector3(motor.tunables.gravity, ladder.reach, swim.waist)
	if _visit_build != _builds or _visit_rules != rules or _visit_stock != stock:
		_visit_build = _builds
		_visit_rules = rules
		_visit_stock = stock
		_tell_visit(map, motor, state, ladder, swim)
	if _own_mech:
		map.mechanics.simulate(motor, state, start, delta)
	var out := _visit.visit(motor, state, start, ladder.wish, ladder.now - ladder._jumped_off_tick, delta)
	if not stock:
		if not ladder.volumes.is_empty():
			ladder.update(motor, state)
		if not swim.volumes.is_empty() and state.mode != ladder.mode_id:
			swim.update(motor, state)
	return out


## Sends [method visit]'s rows: the map's own, and the ladder and water as a player's stock modes describe them.
# hot-script: rules once a map or change of a rule, never in a tick
func _tell_visit(map: FcMap, motor: GSFpsMotor, state: GSFpsState, ladder: FcLadderMode, swim: GSFpsSwimMode) -> void:
	var rows := FcSurfAhead.places(null if _own_mech else map.mechanics, motor.tunables.gravity)
	var climb := PackedFloat64Array()
	var water := PackedFloat64Array()
	if _visit_stock:
		ladder._native_tail(state, null, motor, climb, 0)
		swim._native_tail(state, null, motor, water, 0)
	rows[0][3] = FcMap.PIT_BODY
	rows[0][5] = FcLadderMode.GRAB_SPEED
	rows[0][6] = FcLadderMode.JUMP_OFF_GRACE_TICKS
	var pits := PackedFloat64Array()
	for pit: Dictionary in map.pits:
		var b: AABB = pit["box"]
		pits.append_array([b.position.x, b.position.y, b.position.z, b.size.x, b.size.y, b.size.z])
	_visit.set_rows(rows, pits, climb, water)


## Sends [param player] where the pit [method visit] found leads, as [method FcMap.pit_at] answers; a jail's by its state at
## [param tick]. False when the map's own answer is no pit.
# hot-script: rules only on the tick a pit was found, or for a map script's own pit_at
func send(player: Object, out: PackedFloat64Array, map: FcMap, feet: Vector3, tick: int) -> bool:
	var i := -1 if _own_pits else int(out[FcMapVisit.PIT])
	var pit: Dictionary = map.pit_at(feet, tick) if _own_pits else (map.pits[i] if map.jail == null else map.jail.resolve(i, tick))
	if pit.is_empty():
		return false
	player._volumes_send(pit["to"], float(pit["yaw"]))
	return true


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
	_own_pits = GSNativeHooks.overridden(map, FcMap, MAP_HOOKS, "map_pits")
	_own_mech = mech != null and GSNativeHooks.overridden(mech, FcMapMechanics, HOOKS, "map_mechanics")
	if _own_pits or _own_mech:
		_usable = false
		return false
	# No volumes: nothing to ask, so no library needed. Otherwise without gs-sim's volumes module nobody is marked.
	_usable = _boxes == 0 or GSSim.has(&"volumes")
	if GSSim.has(&"volumes"):
		if _native == null:
			_native = ClassDB.instantiate(&"GSSimVolumes")
		_native.clear()
		var bits := bits_of(map)
		for i in range(_boxes):
			_native.add_masked(boxes[i], bits[i])
	return _usable
