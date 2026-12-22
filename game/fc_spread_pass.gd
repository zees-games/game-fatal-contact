extends RefCounted
## The spread states of resting and cooling weapons in gs-sim (cvar sv_native_weapon_spread, docs/native-server-tick.md):
## gs-weapon's [code]idle_lend[/code] / [code]cooling_lend[/code] lends one, one [code]run_spreads[/code] call ticks them all
## from the motor's row, and any script read or write of a state takes it back first.

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_sim.gd")
const FcPlayerRow := preload("fc_player_row.gd")
## `GSSimPlayerState`'s level with `lend_spread` and `run_spreads`.
const STATE_API := 3
## gs-weapon's level with `GSWeaponArsenal.idle_lend`.
const GSW_LEVEL := 82
## gs-weapon's level with `GSWeaponArsenal.cooling_lend`.
const GSW_COOL_LEVEL := 83
## The levels of `GSSimPlayerState` and `GSSimServerTick` whose walk queues the settled turns' spreads itself.
const DUE_STATE_API := 11
const DUE_TICK_API := 13

## cvar sv_native_weapon_spread: 1 lends resting weapons' spread states, 0 joins each to the idle batch every tick.
static var enabled := true
## cvar sv_native_walk_spread: 1 lets gs-sim's walk queue the spreads of the settled turns it takes, 0 lists each here.
static var due_enabled := true
static var _checked := false
static var _ok := false
## Idle ticks run on lent states, and the ones gs-sim declined, for the parity suite.
static var ticks: int = 0
static var declines: int = 0
## The cooling ticks among [member ticks].
static var cool_ticks: int = 0
static var _cooling := false
static var _due_ok := false
## The ticks among [member ticks] gs-sim queued itself.
static var due_ticks: int = 0

## Whether this tick's resting players may be taken ([method begin]).
var on := false
## The table whose posture rules are set.
var _ruled: Object = null
var _state: Object = null
var _slots := PackedInt64Array()
var _players: Array[FcPlayerBody] = []
## Players in gs-sim's own queue since the last [method flush].
var _due: int = 0


## Readies the pass for a tick whose lanes [param state] just answered.
func begin(state: Object) -> void:
	on = enabled and FcPlayerBody.post_outcome_fast and FcPlayerBody.weapon_idle_batch and not FcPlayerBody.posture_verify \
			and _available()
	if on and state != _ruled:
		_ruled = state
		state.set_spread_rules(GSFpsState.Mode.GROUND, GSWeaponAccuracyClass.FLINCH_SEC)
	_state = state


static func _available() -> bool:
	if not _checked:
		_checked = true
		var api: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"API")
		var gsw := GSAddonApi.build_level("gs_weapon")
		_ok = api >= STATE_API and gsw >= GSW_LEVEL
		_cooling = gsw >= GSW_COOL_LEVEL
		_due_ok = _ok and api >= DUE_STATE_API and ClassDB.class_exists(FcPlayerRow.TICK_CLASS) \
				and ClassDB.class_get_integer_constant(FcPlayerRow.TICK_CLASS, &"API") >= DUE_TICK_API
		if not _ok:
			GSLog.warn(FcNativePhases.CHANNEL, "sv_native_weapon_spread needs GSSimPlayerState API %d (have %d) and gs_weapon level %d (have %d); idle weapons stay in the per-tick batch" % [STATE_API, api, GSW_LEVEL, gsw])
	return _ok


## Whether [param player]'s idle or cooling weapon tick at [param tick] is gs-sim's (run by [method flush]). False leaves it
## to the caller: not resting or cooling, moved after the motor, seen in first person, under spawn protection, or not lendable.
func take(player: FcPlayerBody, tick: int) -> bool:
	var row: FcPlayerRow = player.state_row
	var weapons := player.weapons
	var cool := player._cool_now
	if player._post_moved or player._rig_viewed:
		return false
	if cool:
		if not _cooling or not row.cools(tick, weapons):
			return false
	elif not row.rests(tick, weapons):
		return false
	var health := player.health
	if health.invulnerable or tick <= health.invulnerable_until_tick:
		return false
	if cool:
		if not row.cooling_lent() or not row.cooling_tick(tick):
			return false
		cool_ticks += 1
	elif not row.spread_lent():
		return false
	put(player, tick)
	return true


## Queues [param player]'s lent state for [method flush] and books its weapon tick as run.
func put(player: FcPlayerBody, tick: int) -> void:
	var row: FcPlayerRow = player.state_row
	var _a := _slots.append(~row.slot if player.controller.state.sprinting else row.slot)
	_players.append(player)
	player.weapons._last_tick = tick
	row.idled(tick)


## [method put] for a settled turn gs-sim's walk took and queued itself, all but a player who holds sprint.
func put_walked(player: FcPlayerBody, tick: int) -> void:
	if (player.controller.state.previous_buttons & GSFpsCommand.BUTTON_SPRINT) != 0:
		put(player, tick)
		return
	_due += 1
	player.weapons._last_tick = tick
	player.state_row.idled(tick)


## Takes [param player] out of gs-sim's queue: his turn is walked in script after all.
func withdraw(player: FcPlayerBody) -> void:
	var _was: bool = _state.withdraw_spread(player.state_row.slot)


## Runs the taken ticks, gs-sim's own queue among them. Returns the resting players gs-sim declined, their states back in
## script and not ticked; a declined cooling one gets its spread tick here. [param roster]: the game's players by id.
func flush(tick: int, roster: Dictionary) -> Array[FcPlayerBody]:
	var left: Array[FcPlayerBody] = []
	if _due > 0:
		ticks += _due
		due_ticks += _due
		_due = 0
		var refused: PackedInt64Array = _state.run_due_spreads(tick)
		if not refused.is_empty():
			for id: int in roster:
				var walked: FcPlayerBody = roster[id]
				if walked.state_row != null and refused.has(walked.state_row.slot):
					_declined(walked, tick, left)
	if _slots.is_empty():
		return left
	ticks += _slots.size()
	var declined: PackedInt64Array = _state.run_spreads(_slots, tick)
	for entry in declined:
		_declined(_players[_slots.find(entry)], tick, left)
	_slots.clear()
	_players.clear()
	return left


## Takes [param player]'s state back after gs-sim refused its tick; [param left] gets him unless his spread is ticked here.
func _declined(player: FcPlayerBody, tick: int, left: Array[FcPlayerBody]) -> void:
	player.state_row.recall_spread()
	declines += 1
	if player._cool_now:
		var _still := player._idle_row()
		player.state_row.cooling_declined(tick)
	else:
		left.append(player)
