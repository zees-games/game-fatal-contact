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
const FcSideLoops := preload("fc_side_loops.gd")
const CHANNEL := &"rust_tick"
## The bookkeeping: what each order claims to have seen, which row is which shot, the spans the world runs them in, what stays in
## script and why. `GSSimFcShotTurn` asks it about each shot.
var rust: Object = FcSideLoops.make_native(&"GSSimFcShots", &"claims")
## Shots this left to the script since the start, and why: reason to times.
var scripted: int:
	get:
		return rust.counts().x
var kept: Dictionary:
	get:
		return rust.kept()
## Native shots traced against players put back to what the shooter was shown.
var rewound: int:
	get:
		return rust.counts().y

## gs-combat's half; its counters are read by the harness. Null while shots stay in script.
var native: RefCounted = null
var broken := ""

var _game: Node = null
## The tick's shots by their row of `fired`, filled by [member rust]: GameSpice Combat takes it by this type.
var _by_row: Dictionary[int, GSShot] = {}
var _loading_heard: Callable = Callable()
var _effects_heard: Object = null
var _guard_heard: Object = null
var _rate_seen := 0


func _init() -> void:
	rust.setup(_by_row, _say_kept, GSMatch.State.WARMUP)


func open(world: Object) -> void:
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
	rust.open(world, native)
	native.shown = Callable(rust, &"shown")
	native.standing = Callable(rust, &"standing")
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
	rust.begin(game, tick)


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


## Each order's claim: the tick its client measured from, and how far behind it drew the others. Returns [param rows] with both.
func claims(rows: PackedFloat64Array, stride: int, commands: Dictionary, tick: int) -> PackedFloat64Array:  # perf-lint: allow untyped_array the game's own command table
	return rust.claims(rows, stride, commands, tick)


## The turns are taken: [param outcomes] and the row of `fired` each came from ([param at]).
func fired(outcomes: Dictionary[int, GSWeaponOutcome], at: Dictionary[int, int], by_script: Dictionary[int, bool]) -> void:
	rust.fired(outcomes, at, by_script)


func forget() -> void:
	rust.forget()


## Every outcome is posted: these are the tick's shots.
func offer(shots: Array[GSShot]) -> void:
	rust.offer(shots)


func _say_kept(why: String) -> void:
	GSLog.info(CHANNEL, "sv_rust_tick: shots stay in script: %s" % why)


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
	var keeps: bool = (effects == null or (effects.get_script() == GSEffectManager and effects.has_signal(&"scales_changed"))) \
			and (guard == null or guard.get_script() == GSSpawnProtection)
	rust.stand_anew(keeps)
	if &"standing_moved" in native:
		native.standing_moved = Callable(rust, &"standings_moved") if keeps and tells else Callable()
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
	rust.stand_moved(entity)


func _on_scales_changed(entity: int) -> void:
	rust.stand_moved(entity)


func _on_guard_granted(key: String, _until_tick: int) -> void:
	rust.stand_moved(key.to_int())


## Where [param shooter] was last shown the others this tick, empty for a shot traced unrewound or in script.
func shown_to(shooter: int) -> PackedFloat64Array:
	return rust.shown_to(shooter)


## One line for a harness.
func summary() -> String:
	if native == null:
		return "native shots=0 (%s) script shots=%d" % [broken, scripted]
	return "native shots=%d rewound=%d hits=%d kills=%d mismatches=%d %s script shots=%d kept=%s" % [
		native.shots, rewound, native.hits, native.kills, native.mismatches, native.mismatch, scripted, kept]
