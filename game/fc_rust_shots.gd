extends RefCounted
## The roster's hitscan shots, strikes and damage in gs-sim's GSSimWorld (`sv_rust_tick`), applied to the script's own GSHealth so
## signals, score and HUD hang where they did. A shot the world cannot run goes to the script in its place (reasons logged once,
## counted in [member kept]), with the vitals gone over again in between. Projectiles are script's.

const FcGlassTrace := preload("fc_glass_trace.gd")
const FcTunables := preload("fc_player_tunables.gd")
## By path: a gs-combat below [constant LEVEL] has no such script, and this file must still parse.
const SHOTS_SCRIPT := "res://addons/gs_combat/resolve/gs_combat_native_world.gd"
## The game's own, which extends it: the built-in maps' floor and boxes.
const FC_SHOTS_SCRIPT := "res://game/fc_native_combat.gd"
const LEVEL := 12
const WORLD_API := 9
const FcPlayerBody := preload("fc_player_sim.gd")
const FcRosterGuns := preload("fc_roster_guns.gd")
const CHANNEL := &"rust_tick"
const FIRED := 44
const COMMAND_LAG := 2
const COMMAND_BASE := 3
const _NONE: Array = []
## The end of a span that runs to the last shot.
const LAST := 1 << 40
## Numbers in one standing row, and how many rows are kept before all are worked out again (monsters come and go).
const STANDING := 4
const STANDINGS_KEPT := 512

enum Tick { WAITING, NATIVE, SCRIPT }

## Shots this left to the script since the start, and why: reason to times.
var scripted := 0
var kept: Dictionary[String, int] = {}
## Native shots traced against players put back to what the shooter was shown.
var rewound := 0

## gs-combat's half; its counters are read by the harness. Null while shots stay in script.
var native: RefCounted = null
var broken := ""

var _world: Object = null
var _game: Node = null
var _tick := 0
var _mode := Tick.SCRIPT
var _by_row: Dictionary[int, GSShot] = {}
var _row_of: Dictionary[GSShot, int] = {}
var _offered: Array[GSShot] = []
## A native shot's row to the end of its span: the row of the first shot after it that must wait for the script's.
var _ends: Dictionary[int, int] = {}
## The rows below this one have run; the row the world stopped at for the script (-1: none).
var _until := 0
var _stop := -1
## The script resolved a shot since the vitals went over.
var _owed := false
var _ran := false
## This tick's shooter to the tick its command was measured from.
var _bases: Dictionary[int, int] = {}
## The rows each shooter was last answered this tick, for what their hit takes off (fc_sever.gd).
var _shown_to: Dictionary[int, PackedFloat64Array] = {}
## The earliest tick a rewound shot of this tick looks back to (INF: none rewound).
var _oldest_view := INF
## Entity to its standing as last worked out, erased by the signals of what it is made of. Never written in place: gs-combat
## holds the same array, and empties it when the world made the target anew.
var _stands: Dictionary[int, PackedFloat64Array] = {}
var _keeps_stands := false
## Whose standing may have moved since gs-combat last asked, and whose is worked out each time (loading, or guarded).
var _stands_moved: Dictionary[int, bool] = {}
var _stands_open: Dictionary[int, bool] = {}
var _loading_heard: Callable = Callable()
var _effects_heard: Object = null
var _guard_heard: Object = null
var _rate_seen := 0
var _roster := FcRosterGuns.new()
## Those dead when the rows were last looked over, when gs-sim looked ([member _dead_known]).
var _dead: Array[int] = []
var _dead_known := false


func open(world: Object) -> void:
	_world = world
	if ClassDB.class_get_integer_constant(&"GSSimWorld", &"API") < WORLD_API:
		broken = "GSSimWorld's API is below %d" % WORLD_API
	elif GSAddonApi.build_level("gs_combat") < LEVEL or not ResourceLoader.exists(SHOTS_SCRIPT):
		broken = "gs-combat's API is below %d" % LEVEL
	else:
		native = (load(FC_SHOTS_SCRIPT) as GDScript).new()
		if not native.open(world):
			broken = "gs-combat refused this gs-sim"
			native = null
	if native == null:
		GSLog.info(CHANNEL, "sv_rust_tick: shots and damage stay in script: %s" % broken)
		return
	native.shown = _shown
	native.standing = _standing
	native.known_traces.append(FcGlassTrace)
	GSLog.info(CHANNEL, "sv_rust_tick: hitscan shots, strikes and their damage run in GSSimWorld")


## A new weapon exporter, or the world was bound to another player table: everything goes over again.
func bind(guns: RefCounted) -> void:
	if native == null:
		return
	native.reset()
	native.exporter = guns
	native.defs = guns.get(&"defs")  # perf-lint: allow dynamic_call when the roster changed; the exporter is loaded by path
	guns.set(&"seated", native.owe)


## `FcRustWeapons._push_state`, the one writer of a script's state into its motor row.
var _push_row: Callable


func begin(game: Node, tick: int) -> void:
	_game = game
	_tick = tick


## Before the exporter's refresh.
func prepare() -> void:
	if native == null:
		return
	native.bind(_game.combat)
	native.adjust_known = _game.effects.adjust_damage if _game.effects != null else Callable()
	native.prepare()
	_hear_standings()


## After it, before the orders: every player's hit boxes and target.
func seat(ids: PackedInt64Array, tune: GSFpsTunables) -> void:
	if native == null:
		return
	if tune != null:
		native.crouch_ratio = FcTunables.crouch_zone_ratio(tune.stand_height, tune.crouch_height)
	native.seat(ids)


## Each order's claim: the tick its client measured from, and how far behind it drew the others.
func claims(rows: PackedFloat64Array, stride: int, commands: Dictionary, tick: int) -> void:  # perf-lint: allow untyped_array the game's own command table
	_bases.clear()
	_shown_to.clear()
	_oldest_view = INF
	if native == null:
		return
	if _ran:
		# The script flies the projectiles; the ones the world launched beside them are dropped.
		_ran = false
		_world.call(&"clear_field")  # perf-lint: allow dynamic_call once a tick with shots; gs-sim is reached by name
	for at in range(0, rows.size(), stride):
		var id := int(rows[at])
		var pair: Array = commands.get(id, _NONE)  # perf-lint: allow untyped_array the game's own command table
		if pair.size() <= COMMAND_LAG or float(pair[COMMAND_LAG]) < 0.0:
			continue
		var base := tick
		if pair.size() > COMMAND_BASE and int(pair[COMMAND_BASE]) >= 0:
			base = mini(int(pair[COMMAND_BASE]), tick)
		rows[at + 8] = base
		rows[at + 9] = float(pair[COMMAND_LAG])
		_bases[id] = base
		_oldest_view = minf(_oldest_view, base - float(pair[COMMAND_LAG]))


## The turns are taken: [param outcomes] and the row of `fired` each came from ([param at]).
func fired(outcomes: Dictionary[int, GSWeaponOutcome], at: Dictionary[int, int], by_script: Dictionary[int, bool]) -> void:
	if native == null:
		return
	for id in at:
		if by_script.has(id) or outcomes[id].shots.is_empty():
			continue
		var shot := outcomes[id].shots[0]
		@warning_ignore("integer_division")
		var row := at[id] / FIRED
		_by_row[row] = shot
		_row_of[shot] = row


func forget() -> void:
	_by_row.clear()
	_row_of.clear()
	_mode = Tick.SCRIPT


## Every outcome is posted: these are the tick's shots.
func offer(shots: Array[GSShot]) -> void:
	_offered = shots
	_mode = Tick.SCRIPT if shots.is_empty() else Tick.WAITING


## The game is about to resolve [param shot]. True: the world did, and what it did has been raised.
func take(shot: GSShot) -> bool:
	if _mode == Tick.WAITING:
		_decide()
	if _mode != Tick.NATIVE:
		scripted += 1
		return false
	var row: int = _row_of.get(shot, -1)
	if not _ends.has(row):
		return _hand_over()
	if row >= _until and row != _stop:
		if _owed:
			_owed = false
			native.resend_vitals()
		_run(row, _ends[row])
	if row == _stop:
		_until = row + 1
		_stop = -1
		_keep("the world handed a shot back")
		return _hand_over()
	native.raise(row, shot)
	if _bases.has(shot.attacker):
		rewound += 1
	for damage in shot.damages:
		if damage.context.has("traded"):
			_game._unlag_traded[damage.victim] = true
	return true


func _hand_over() -> bool:
	_owed = true
	scripted += 1
	return false


func _decide() -> void:
	_mode = Tick.SCRIPT
	if native == null or _world == null:
		return
	var why := ""
	if _game.shot_debug:
		why = "sv_shot_debug is on"
	elif _game.vehicles != null and _game.vehicles.sky_open:
		why = "an aircraft is outside the sky box"
	elif _by_row.is_empty():
		why = "every shot came from a script turn"
	elif not _rows_current():
		why = "a player's motor ran in script: the world has no row to see them by"
	elif _may_trade():
		why = "a rewound shot may trade with a player already dead"
	else:
		native.calm = _game.match_node != null and _game.match_node.state == GSMatch.State.WARMUP
		var guard := _guard()
		native.world_passes_guard = guard != null and guard.rules.world_damage_ignores_protection
		why = native.ready(_world.call(&"fired"), _by_row)  # perf-lint: allow dynamic_call only on a tick with a shot; gs-sim is reached by name
		if why.is_empty():
			why = _plan()
	if not why.is_empty():
		_keep(why)
		return
	_mode = Tick.NATIVE
	_ran = true
	_until = 0
	_stop = -1
	_owed = false


## Cuts the tick's shots into spans, from the last one back: the world runs up to a shot of the script's and waits for it, so
## who hurt whom first stays as it was. The reason it cannot, or "".
func _plan() -> String:
	_ends.clear()
	var end := LAST
	var after := LAST
	var cut := false
	for i in range(_offered.size() - 1, -1, -1):
		var row: int = _row_of.get(_offered[i], -1)
		if row >= after:
			return "the shots come in another order than the world's"
		if row < 0:
			_keep("a script turn's own shot")
			end = after
		elif native.dropped.has(row):
			_keep(native.dropped[row])
			after = row
			end = row
		else:
			_ends[row] = end
			after = row
			if native.fresh.has(row):
				end = row
		cut = cut or end != LAST
	return "this gs-sim cannot run shots in spans" if cut and not native.spans else ""


## Runs [param from] up to [param end], past rows that are no hitscan shot (a launched projectile).
func _run(from: int, end: int) -> void:
	# A span before this one may have written states.
	_rows_current()
	_stop = native.run_span(from, end)
	while _stop >= 0 and not _by_row.has(_stop):
		_stop = native.run_span(_stop + 1, end)
	_until = end if _stop < 0 else _stop


## The world traces players by their motor rows and does not see one whose row is behind its state: writes the rows a script
## changed. False: a living player has no row to write (a lag-compensated mover, run by the script motor).
# native-twin: GSSimRosterGuns.behind
func _rows_current() -> bool:
	var all := true
	var ids: Array[int] = _game.player_ids()
	var look := _roster.finds_behind()
	_dead_known = look != null
	_dead.clear()
	if look != null:
		var rows: PackedInt32Array = look.behind(ids, _game._players)
		for at in range(0, rows.size(), 2):
			var flags := rows[at + 1]
			if flags & FcRosterGuns.NO_ROW != 0:
				all = false
			elif flags & FcRosterGuns.WRITTEN != 0:
				_push_row.call(_game._players[ids[rows[at]]])  # perf-lint: allow dynamic_call only a player a script wrote, on a tick with a shot
			if flags & FcRosterGuns.DEAD != 0:
				_dead.append(ids[rows[at]])
		return all
	for id in ids:
		var p: FcPlayerBody = _game._players[id]
		if not p.health.alive:
			continue
		var motor := p.controller.motor
		if motor.batch_slot < 0 or motor.batch_slot_state != p.controller.state:
			all = false
		elif p.controller.state.batch_dirty:
			_push_row.call(p)  # perf-lint: allow dynamic_call only a player a script wrote, on a tick with a shot
	return all


## A shot that saw a player before they died still meets them (a trade). The world knows only its own kills, and a dead
## player's row is not kept up.
func _may_trade() -> bool:
	if _oldest_view == INF:
		return false
	if _dead_known:
		for id in _dead:
			if float(_game._died_tick.get(id, -1)) >= _oldest_view:
				return true
		return false
	for id: int in _game.player_ids():
		var p: FcPlayerBody = _game._players[id]
		if not p.health.alive and float(_game._died_tick.get(id, -1)) >= _oldest_view:
			return true
	return false


func _keep(why: String) -> void:
	if not kept.has(why):
		kept[why] = 0
		GSLog.info(CHANNEL, "sv_rust_tick: shots stay in script: %s" % why)
	kept[why] += 1


func _guard() -> GSSpawnProtection:
	if _game.player_stack == null:
		return null
	var spawns: GSSpawnDirector = _game.player_stack.spawns
	return spawns.protection if spawns != null else null


## Follows the effects and the spawn guard this game has now. Rows are kept only for the stock classes, which say when one moved.
func _hear_standings() -> void:
	var effects: GSEffectManager = _game.effects.manager if _game.effects != null else null
	var guard := _guard()
	var rate: int = _game.tick_rate
	if effects == _effects_heard and guard == _guard_heard and rate == _rate_seen and _game.loading_fn == _loading_heard:
		return
	_stands.clear()
	_stands_moved.clear()
	_stands_open.clear()
	var tells := _hear_loading()
	_rate_seen = rate
	if effects != _effects_heard:
		if is_instance_valid(_effects_heard) and _effects_heard.is_connected(&"scales_changed", _on_scales_changed):
			_effects_heard.disconnect(&"scales_changed", _on_scales_changed)
		_effects_heard = effects
		if effects != null and effects.has_signal(&"scales_changed"):  # perf-lint: allow dynamic_call only when the game's effects were made anew
			var _c := effects.connect(&"scales_changed", _on_scales_changed)
	if guard != _guard_heard:
		if is_instance_valid(_guard_heard) and _guard_heard.is_connected(&"granted", _on_guard_granted):
			_guard_heard.disconnect(&"granted", _on_guard_granted)
		_guard_heard = guard
		if guard != null:
			var _c := guard.granted.connect(_on_guard_granted)
	_keeps_stands = (effects == null or (effects.get_script() == GSEffectManager and effects.has_signal(&"scales_changed"))) \
			and (guard == null or guard.get_script() == GSSpawnProtection)
	if &"standing_moved" in native:
		native.standing_moved = _standings_moved if _keeps_stands and tells else Callable()
		native.ask_all()


## Follows who is loading; false when the game's hook has no signal to say so. Only gs-game's roster is known to.
func _hear_loading() -> bool:
	var was: Object = _loading_heard.get_object()
	if is_instance_valid(was) and was.has_signal(&"loading_changed") and was.is_connected(&"loading_changed", _on_loading_changed):
		was.disconnect(&"loading_changed", _on_loading_changed)
	_loading_heard = _game.loading_fn
	if not _loading_heard.is_valid():
		return true
	var roster := _loading_heard.get_object() as GSGameRoster
	if roster == null or roster.get_script() != GSGameRoster or _loading_heard != roster.is_loading:
		return false
	return roster.loading_changed.connect(_on_loading_changed) == OK


func _on_loading_changed(entity: int, _loading: bool) -> void:
	_stands_moved[entity] = true


func _on_scales_changed(entity: int) -> void:
	var _had := _stands.erase(entity)
	_stands_moved[entity] = true


func _on_guard_granted(key: String, _until_tick: int) -> void:
	var entity := key.to_int()
	var _had := _stands.erase(entity)
	_stands_moved[entity] = true


## gs-combat's `standing_moved`: everybody else's row is the one [method _standing] gave last.
func _standings_moved() -> PackedInt64Array:
	if _stands_moved.is_empty() and _stands_open.is_empty():
		return PackedInt64Array()
	_stands_moved.merge(_stands_open)
	var ids := PackedInt64Array(_stands_moved.keys())  # perf-lint: allow alloc only while somebody's standing moves
	_stands_moved.clear()
	_stands_open.clear()
	return ids


## What gs-combat asks of every target on a tick with a shot. A row stands until something it is made of moves; one still under
## spawn protection, or loading, is worked out each time (protection can be dropped without a word).
func _standing(id: int) -> PackedFloat64Array:
	var harmable: bool = _game.can_be_harmed(id)
	if not harmable:
		_stands_open[id] = true
	if not harmable or not _keeps_stands:
		return _stand(id, harmable)
	if _stands.has(id):
		var kept_row := _stands[id]
		if kept_row.size() == STANDING and kept_row[3] <= _tick:
			return kept_row
	elif _stands.size() >= STANDINGS_KEPT:
		_stands.clear()
	var row := _stand(id, harmable)
	if row[3] > _tick:
		_stands_open[id] = true
	_stands[id] = row
	return row


## FcEffects.adjust_damage as numbers: dealt and taken scales, untouchable, and the tick spawn protection ends.
func _stand(id: int, harmable: bool) -> PackedFloat64Array:
	var out := PackedFloat64Array([1.0, 1.0, float(not harmable), 0.0])  # perf-lint: allow alloc only for a target whose standing moved
	var effects: GSEffectManager = _game.effects.manager if _game.effects != null else null
	if effects != null:
		out[0] = effects.damage_dealt_scale(id)
		out[1] = effects.damage_taken_scale(id)
		if effects.is_invulnerable(id):
			out[2] = 1.0
	var guard := _guard()
	var left := guard.remaining(str(id), _tick) if guard != null else 0  # perf-lint: allow string_build the ledger is keyed by text; only for a target whose standing moved
	if left > 0:
		out[3] = _tick + left
	return out


## Who [param shooter] was shown where, for the world's lag compensation.
func _shown(shooter: int, view_tick: float) -> PackedFloat64Array:
	var rows: PackedFloat64Array = _game.unlag_rows(shooter, view_tick, _bases.get(shooter, _tick))
	_shown_to[shooter] = rows
	return rows


## What [method _shown] last answered [param shooter] this tick, empty for a shot traced unrewound or in script.
func shown_to(shooter: int) -> PackedFloat64Array:
	return _shown_to.get(shooter, PackedFloat64Array())


## One line for a harness.
func summary() -> String:
	if native == null:
		return "native shots=0 (%s) script shots=%d" % [broken, scripted]
	return "native shots=%d rewound=%d hits=%d kills=%d mismatches=%d %s script shots=%d kept=%s" % [
		native.shots, rewound, native.hits, native.kills, native.mismatches, native.mismatch, scripted, kept]
