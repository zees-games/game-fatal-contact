extends RefCounted

## Who a map's hurt volumes or resupply lockers pulse this tick, from gs-sim ([code]GSSimMapPulses[/code]): the walk over the
## players, the volumes and the waits between two pulses are native. The game hears only of a pulse and applies its rule.

const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcNativePhases := preload("fc_native_phases.gd")

var _native: Object = ClassDB.instantiate(&"GSSimMapPulses")
var _shared := false
var _seconds := 0.0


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
# native-twin: GSSimMapPulses.prepare
func prepare(volumes: Array[Dictionary], tick: int, rate: int) -> void:
	if _native != null:
		_native.prepare(volumes, tick, rate, Vector3(FcPlayerTunables.radius_m(), FcPlayerTunables.stand_height_m(),
			FcPlayerTunables.crouch_height_m()), FcMapMechanics.TOUCH_BELOW, _seconds, _shared)


## A new world: nobody waits.
func reset() -> void:
	if _native != null:
		_native.reset()
