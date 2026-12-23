extends RefCounted
## The roster's hitscan shots, strikes and damage in gs-sim's GSSimWorld (`sv_rust_tick`, gs_combat_native_world.gd), applied to the
## script's own GSHealth so every signal, score and HUD hangs where it did. A shot the world cannot
## run goes to the script in its place among the others (each reason logged once, counted in [member kept]); between the two the
## vitals go over again. Projectiles are launched and flown by script.

const FcGlassTrace := preload("fc_glass_trace.gd")
const FcTunables := preload("fc_player_tunables.gd")
## By path: a gs-combat below [constant LEVEL] has no such script, and this file must still parse.
const SHOTS_SCRIPT := "res://addons/gs_combat/resolve/gs_combat_native_world.gd"
## The game's own, which extends it: the built-in maps' floor and boxes.
const FC_SHOTS_SCRIPT := "res://game/fc_native_combat.gd"
const LEVEL := 12
const WORLD_API := 9
const CHANNEL := &"rust_tick"
const FIRED := 44
const COMMAND_LAG := 2
const COMMAND_BASE := 3
const _NONE: Array = []
## The end of a span that runs to the last shot.
const LAST := 1 << 40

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
	elif _by_row.is_empty():
		why = "every shot came from a script turn"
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
	_stop = native.run_span(from, end)
	while _stop >= 0 and not _by_row.has(_stop):
		_stop = native.run_span(_stop + 1, end)
	_until = end if _stop < 0 else _stop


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


## FcEffects.adjust_damage as numbers: dealt and taken scales, untouchable, and the tick spawn protection ends.
func _standing(id: int) -> PackedFloat64Array:
	var out := PackedFloat64Array([1.0, 1.0, float(not _game.can_be_harmed(id)), 0.0])  # perf-lint: allow alloc only on a tick with a shot
	var effects: GSEffectManager = _game.effects.manager if _game.effects != null else null
	if effects != null:
		out[0] = effects.damage_dealt_scale(id)
		out[1] = effects.damage_taken_scale(id)
		if effects.is_invulnerable(id):
			out[2] = 1.0
	var guard := _guard()
	var left := guard.remaining(str(id), _tick) if guard != null else 0  # perf-lint: allow string_build the ledger is keyed by text; only on a tick with a shot
	if left > 0:
		out[3] = _tick + left
	return out


## Who [param shooter] was shown where, for the world's lag compensation.
func _shown(shooter: int, view_tick: float) -> PackedFloat64Array:
	return _game.unlag_rows(shooter, view_tick, _bases.get(shooter, _tick))


## One line for a harness.
func summary() -> String:
	if native == null:
		return "native shots=0 (%s) script shots=%d" % [broken, scripted]
	return "native shots=%d rewound=%d hits=%d kills=%d mismatches=%d %s script shots=%d kept=%s" % [
		native.shots, rewound, native.hits, native.kills, native.mismatches, native.mismatch, scripted, kept]
