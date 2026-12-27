extends RefCounted

## Who a map's hurt volumes or resupply lockers pulse this tick, from gs-sim ([code]GSSimMapPulses[/code]): the walk over the
## players, the volumes and the waits between two pulses are native. The game hears only of a pulse and applies its rule.

const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcNativePhases := preload("fc_native_phases.gd")

var _native: Object = ClassDB.instantiate(&"GSSimMapPulses")
var _shared := false
var _seconds := 0.0
## What the volumes were last taken from; a map that changes its volumes makes a new list.
var _from: Variant = null
var _hull := Vector4(-1.0, -1.0, -1.0, -1.0)


## [param shared]: after a pulse a player waits [param seconds] for any of the volumes, else for that one alone.
func _init(shared: bool, seconds: float) -> void:
	_shared = shared
	_seconds = seconds
	if _native == null:
		FcNativePhases.warn_off("map hurt and lockers", "GSSimMapPulses")


## (player id, index into [param volumes]) of every pulse due at [param tick], off [param table] ([method FcGame.state_table]).
## Index -1: the script moved that player since the motor did; ask [method at].
# native-twin: GSSimMapPulses.pulses
func due(volumes: Array[Dictionary], table: Object, tick: int, rate: int) -> PackedInt64Array:
	if table == null or _native == null:
		return PackedInt64Array()
	prepare(volumes, tick, rate)
	return _native.pulses(table, tick)  # perf-lint: allow dynamic_call one call a tick; a library class is not a type here


## The volumes that pulse one player standing at [param feet] now.
# native-twin: GSSimMapPulses.pulse_at
func at(id: int, team: int, feet: Vector3, crouch: float, tick: int) -> PackedInt64Array:
	if _native == null:
		return PackedInt64Array()
	return _native.pulse_at(id, team, feet, crouch, tick)


## Hands over the volumes and the hull when either changed. A new tick rate keeps the seconds each player still waits.
func prepare(volumes: Array[Dictionary], tick: int, rate: int) -> void:
	if _native == null:
		return
	if not is_same(_from, volumes):
		_from = volumes
		_native.set_volumes(rows(volumes), _shared)
	var hull := Vector4(FcPlayerTunables.radius_m(), FcPlayerTunables.stand_height_m(), FcPlayerTunables.crouch_height_m(), rate)
	if hull != _hull:
		if _hull.w > 0.0 and _hull.w != hull.w:
			_native.rescale(tick, hull.w / _hull.w)
		_hull = hull
		_native.set_rules(FcPlayerTunables.radius_m(), FcMapMechanics.TOUCH_BELOW, FcPlayerTunables.stand_height_m(),
			FcPlayerTunables.crouch_height_m(), maxi(1, roundi(_seconds * float(rate))))


## Seven floats a volume: position, size, the side it serves (0 = both).
static func rows(volumes: Array[Dictionary]) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for v in volumes:
		var box: AABB = v["box"]
		out.append_array(PackedFloat32Array([box.position.x, box.position.y, box.position.z,
			box.size.x, box.size.y, box.size.z, float(v.get("team", 0))]))
	return out


## A new world: nobody waits.
func reset() -> void:
	if _native != null:
		_native.reset()
