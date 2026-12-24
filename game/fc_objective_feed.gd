extends RefCounted

## Who stands where, for gs-objective's native tick (`sv_native_objectives`): GSSimWorld reads the living off the player table
## and the motor rows it already holds ([code]begin_objectives[/code]), so no key and no position is passed over. Teams and the
## capture rule are still asked of the script, for the people in an area or followed. Null has gs-objective ask `living_fn`.

const FcPaths := preload("fc_paths.gd")
const FcPlayer := preload("fc_player.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const PLAYER_SCRIPT := "res://game/fc_player.gd"
const WORLD := &"GSSimWorld"
const METHOD := &"begin_objectives"
const CHANNEL := "arena.objectives"

## Ticks fed from the world, for a suite to check that it ran.
static var fed := 0

## Untyped on purpose: a typed reference back to fc_game.gd closes a preload cycle, as in fc_objectives.gd.
var game: Node = null

var _able := ClassDB.class_exists(WORLD) and ClassDB.class_has_method(WORLD, METHOD)
var _world: Object = null
var _sim: Object = null
var _ids: Array[int] = []
## Whether every player of [member _ids] is a plain FcPlayer, whose life the player table holds.
var _plain := false
var _ask := _position_of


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
	_plain = true
	var plain := FcPaths.rebase(PLAYER_SCRIPT)
	for id in ids:
		var player: FcPlayer = game.player_for(id)
		var script: Script = player.get_script() if player != null else null
		if script != null and script.resource_path != plain:
			_plain = false
			GSLog.info(CHANNEL, "sv_native_objectives: the living are read in script: player %d's %s overrides FcPlayer" % [id, script.resource_path])  # perf-lint: allow string_build once a roster change
			return
	var rows := PackedInt64Array()
	var _r := rows.resize(ids.size() * 3)
	world.call(&"set_objectives", sim)  # perf-lint: allow dynamic_call once a roster change
	_plain = bool(world.call(&"set_participants", PackedInt64Array(ids), keys, rows))  # perf-lint: allow dynamic_call once a roster change


## Where a player whose motor row is not current stands: what the presence's own position answers.
func _position_of(id: int) -> Vector3:
	var player: FcPlayer = game.player_for(id)
	if player == null or player.controller == null:
		return Vector3(1e9, 1e9, 1e9)
	return player.controller.state.position
