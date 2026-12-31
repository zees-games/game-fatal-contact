extends RefCounted

const FcLadderMode := preload("../maps/fc_ladder_mode.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcMapVisit := preload("../maps/fc_map_visit.gd")

## What a map's volumes mean for the players this tick: gs-sim's [code]GSSimVolumes[/code] marks the
## batched players clear of every one ([code]GSSimFcPlayersCall[/code]), and `GSSimOwnTick.visit_volumes` runs them on a player the server's native turn left
## over, or the client's own. A player marked clear skips them in [method FcPlayerSim._post_head]; the reaches are generous ([constant SLACK]) and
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
## Counts the builds of the set, and what [method _tell_batch] last told: the build, the batch by instance id, the gravity, the answer.
var _builds := 0
var _told_build := -1
var _told_batch := 0
var _told_gravity := 0.0
var _told := false
## The gs-sim call of `GSSimOwnTick.visit_volumes`, and what its rows were told from: the build, gravity, ladder reach, waist, and stock modes or not.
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


func _tell_batch(native: Object, map: FcMap, gravity: float) -> bool:
	return GSSimVolumes.tell_batch_fc(self, native, map, gravity)


func _tell_visit(map: FcMap, motor: GSFpsMotor, state: GSFpsState, ladder: FcLadderMode, swim: GSFpsSwimMode) -> void:
	GSSimVolumes.tell_visit_fc(self, map, motor, state, ladder, swim)


func send(player: Object, out: PackedFloat64Array, map: FcMap, feet: Vector3, tick: int) -> bool:
	return GSSimVolumes.send_fc(self, player, out, map, feet, tick)


func _build(map: Object) -> bool:
	return GSSimVolumes.build_fc(self, map)
