extends RefCounted

## Who stands where, for gs-objective's native tick (`sv_native_objectives`): GSSimWorld reads the living off the player table
## and the motor rows it already holds ([code]begin_objectives[/code]), so no key and no position is passed over. Teams and the
## capture rule are still asked of the script, for the people in an area or followed. Null has gs-objective ask `living_fn`.
## [method step] is the flags' (`sv_native_objectives 1`): one call runs a tick in which no flag changes hands.

const FcPaths := preload("fc_paths.gd")
const FcPlayer := preload("fc_player.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const PLAYER_SCRIPT := "res://game/fc_player.gd"
const WORLD := &"GSSimWorld"
const METHOD := &"begin_objectives"
const STEP_METHOD := &"step_flags"
## The gs-objective API level that has `flag_step_fn`.
const LEVEL := 5
## What `step_flags` adds to the place it got to: a flag is carried, a flag lies dropped.
const CARRIED := 1 << 17
const DROPPED := 1 << 18
const CHANNEL := "arena.objectives"

## Ticks fed from the world, for a suite to check that it ran.
static var fed := 0
## Flag ticks run by [method step], for the same reason.
static var stepped := 0

## Untyped on purpose: a typed reference back to fc_game.gd closes a preload cycle, as in fc_objectives.gd.
var game: Node = null

var _able := ClassDB.class_exists(WORLD) and ClassDB.class_has_method(WORLD, METHOD)
var _world: Object = null
var _sim: Object = null
var _ids: Array[int] = []
## Whether every player of [member _ids] is a plain FcPlayer, whose life the player table holds.
var _plain := false
var _ask := _position_of

## What the last [method step] answered, or -1 for a tick the script ran: the game clears it before each tick.
var bits := -1
var _steps := ClassDB.class_exists(WORLD) and ClassDB.class_has_method(WORLD, STEP_METHOD)
var _step_world: Object = null
var _step_ids: Array[int] = []
var _step_flags: Array = []  # perf-lint: allow untyped_array gs-objective's callable hands its typed array over as it is
var _step_ready := false


## `GSObjectivePresence.feed_fn`, with the roster's [param ids] and their [param keys] in the same order.
func feed(sim: Object, objectives: Array, ids: Array[int], keys: PackedStringArray) -> Variant:  # perf-lint: allow untyped_array gs-objective's callable hands its typed array over as it is
	if not _able or FcSideLoops.objectives == 0 or game.state_table() == null:
		return null
	var world: Object = game._rust_tick.world() if game._rust_tick != null else null
	if world == null:
		return null
	if world != _world or sim != _sim or not is_same(ids, _ids):
		_take(world, sim, ids, keys)
	if not _plain:
		return null
	var places: PackedInt32Array = world.call(METHOD, objectives, _ask)  # perf-lint: allow dynamic_call GSSimWorld cannot be named: a shell without it must still parse
	fed += int(bool(sim.call(&"ready")))  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	return places


func _take(world: Object, sim: Object, ids: Array[int], keys: PackedStringArray) -> void:
	_world = world
	_sim = sim
	_ids = ids
	_plain = _all_plain(ids)
	if not _plain:
		return
	var rows := PackedInt64Array()
	var _r := rows.resize(ids.size() * 3)
	world.call(&"set_objectives", sim)  # perf-lint: allow dynamic_call once a roster change
	_plain = bool(world.call(&"set_participants", PackedInt64Array(ids), keys, rows))  # perf-lint: allow dynamic_call once a roster change


## `GSObjectivePresence.flag_step_fn`: [param flags] from the one at [param from] on, or -1 for the script's tick.
# native-twin: GSSimWorld.step_flags
func step(flags: Array, from: int, tick: int, ids: Array[int], keys: PackedStringArray) -> int:  # perf-lint: allow untyped_array gs-objective's callable hands its typed array over as it is
	bits = -1
	if not _steps or FcSideLoops.objectives != 1 or game._rust_tick == null or game.state_table() == null:
		return -1
	var world: Object = game._rust_tick.world()
	if world == null:
		return -1
	if world != _step_world or not is_same(ids, _step_ids) or not is_same(flags, _step_flags):
		_step_world = world
		_step_ids = ids
		_step_flags = flags
		_step_ready = _all_plain(ids) and bool(world.call(&"set_flags", flags, PackedInt64Array(ids), keys))  # perf-lint: allow dynamic_call once a roster change
	if not _step_ready:
		return -1
	bits = int(world.call(STEP_METHOD, flags, from, tick, _ask))  # perf-lint: allow dynamic_call GSSimWorld cannot be named: a shell without it must still parse
	stepped += int(bits >= 0)
	return bits


## Whether a flag may be [param state] ([constant DROPPED] or [constant CARRIED]) after this tick: true where the script
## ran it, as nothing was said of the flags then.
func may_have(state: int) -> bool:
	return bits < 0 or bits & state != 0


## Whether every player is a plain FcPlayer. One whose script overrides it may answer for its own life and place.
# hot-script: asked again only when the roster changes
func _all_plain(ids: Array[int]) -> bool:
	var plain := FcPaths.rebase(PLAYER_SCRIPT)
	for id in ids:
		var player: FcPlayer = game.player_for(id)
		var script: Script = player.get_script() if player != null else null
		if script != null and script.resource_path != plain:
			GSLog.info(CHANNEL, "sv_native_objectives: the living are read in script: player %d's %s overrides FcPlayer" % [id, script.resource_path])  # perf-lint: allow string_build once a roster change
			return false
	return true


## Where a player whose motor row is not current stands: what the presence's own position answers.
func _position_of(id: int) -> Vector3:
	var player: FcPlayer = game.player_for(id)
	if player == null or player.controller == null:
		return Vector3(1e9, 1e9, 1e9)
	return player.controller.state.position
