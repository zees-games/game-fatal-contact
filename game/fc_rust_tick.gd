extends RefCounted
## `sv_rust_tick` (default on): parts of the server tick run in gs-sim's GSSimWorld: flashlights, weapon turns
## (fc_rust_weapons.gd), hitscan damage (fc_rust_shots.gd), objective players (fc_objective_feed.gd).
## A player whose script is not FcPlayer keeps the script for all (logged once).

const FcPlayerGate := preload("fc_player_walk_gate.gd")
const PLAYER_SCRIPT := "res://game/fc_player.gd"
const FcPaths := preload("fc_paths.gd")
## [constant PLAYER_SCRIPT] where this copy of the game is mounted.
static var _player_path := FcPaths.rebase(PLAYER_SCRIPT)
## The GSSimWorld API this is written against.
const API := 3
const FcRustWeapons := preload("fc_rust_weapons.gd")
const FcNativeTick := preload("fc_native_tick.gd")
const FcHullGrid := preload("fc_hull_grid.gd")
const CHANNEL := &"rust_tick"

static var enabled := true
## The weapon turns' half of the switch.
var guns := FcRustWeapons.new()

var _world: RefCounted = null
var _on := false
## The roster generation and the switch [method _mark_lamps] last ran for.
var _lamp_gen := -1
var _lamp_on := false
## Whether the world steps the flashlights from the players themselves (`step_roster_lamps`, gs-sim API 22).
var _lamps_whole := false
var _ask_rules := _lamp_rules
## Flashlight rows the world has stepped, for a harness to report that it ran.
var stepped := 0
## Why the whole tick stays in script; empty while the world runs.
var _refused := ""
## Player id to `[on, charge, held]` as the world holds it, to seed it again after a script wrote one of them.
var _lamps: Dictionary[int, Array] = {}
## Players already logged as kept in script.
var _overridden: Dictionary[int, bool] = {}
## Whether this match's blockers ([method blockers]) have been logged.
var _told := false


static func add_cvar(m: GSModule) -> void:
	m.add_cvar("sv_rust_tick", "1" if enabled else "0",
		"1: gs-sim's GSSimWorld runs the parts of the server tick it can (now: flashlights, weapon turns, hitscan shots and their damage); any overridden part stays in script, and movement, projectiles and objectives have their own sv_native_* switches; 0: the script tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			enabled = new_value.to_float() >= 0.5)


## The world while it runs the tick's parts, else null; its rows are this tick's from [method begin] on.
func world() -> RefCounted:
	return _world if _on else null


## Before the players' turns: marks whose flashlight press is left for [method flush].
func begin(authority: bool, ids: PackedInt64Array, roster: Array, game: Node, native_tick: FcNativeTick, gen: int, tick: int) -> void:  # perf-lint: allow untyped_array the game's roster is Array[FcPlayer], which this cannot name without a preload cycle
	var want := enabled and authority
	if not want and not _on:
		return
	_on = want and _open()
	if not _on:
		_lamps.clear()
		guns.stand_down(tick)
		guns.turns_on = false
	if _on and not _told:
		_told = true
		var why := blockers(game.get(&"combat"))  # perf-lint: allow dynamic_call once a match; FcGame cannot be named without a preload cycle
		for part: String in why:
			GSLog.info(CHANNEL, "sv_rust_tick: %s stay in script: %s" % [part, "; ".join(why[part])])
	if gen != _lamp_gen or _on != _lamp_on:
		_lamp_gen = gen
		_lamp_on = _on
		_mark_lamps(roster)
	if _on:
		guns.shots.begin(game, tick)
		guns.game = game
		guns.begin(_world, native_tick.state, FcHullGrid.batch and not GSFpsMotor.profile and native_tick.state_holds(gen), ids, roster, tick)


## Who has the flashlight stepped here: only a change of the roster or of this tick's lane changes it.
func _mark_lamps(roster: Array) -> void:  # perf-lint: allow untyped_array as in begin
	for p: FcPlayerGate in roster:
		if p == null:
			continue
		if not _on:
			p.rust_lamp = false
		elif not p.rust_lamp:
			p.rust_lamp = _runs(p)


## Whether the batched loop must run however few players there are: the weapon turns are taken after it, so below
## FcHullGrid.min_players (12) no turn would run natively.
func wants_loop() -> bool:
	return _on and guns.can_run()


## The GDScript hooks installed on [param combat] that keep every shot in script, by part; anything else that keeps a
## tick's shots there is counted in fc_rust_shots.gd. Team, shot feet and shot crouch hooks go over as data.
static func blockers(combat: GSCombatManager) -> Dictionary[String, PackedStringArray]:
	var shots := PackedStringArray()
	if combat != null:
		for hook: StringName in [&"pass_through_fn", &"limb_target_fn"]:
			if (combat.get(hook) as Callable).is_valid():  # perf-lint: allow dynamic_call once a match
				shots.append("%s is set" % hook)
		if not combat.trace is GSTracePhysics and not (combat.trace is GSTraceFlat and ClassDB.class_has_method(&"GSSimWorld", &"set_flat_walls")):
			shots.append("this map's trace is neither a physics one nor one this gs-sim has flat walls for")
	var out: Dictionary[String, PackedStringArray] = {}
	if not shots.is_empty():
		out["shots and damage"] = shots
	return out


## Makes the world once. False (logged once) without a gs-sim library that has it.
func _open() -> bool:
	if _world != null:
		return true
	if not _refused.is_empty():
		return false
	if not ClassDB.class_exists(&"GSSimWorld"):
		_refused = "this gs-sim library has no GSSimWorld"
	elif ClassDB.class_get_integer_constant(&"GSSimWorld", &"API") < API:
		_refused = "GSSimWorld's API is below %d" % API
	if not _refused.is_empty():
		GSLog.info(CHANNEL, "sv_rust_tick 1, but the whole tick runs in script: %s" % _refused)
		return false
	_world = ClassDB.instantiate(&"GSSimWorld")
	_lamps_whole = ClassDB.class_has_method(&"GSSimWorld", &"step_roster_lamps")
	GSLog.info(CHANNEL, "sv_rust_tick: flashlights, weapon turns and hitscan shots run in GSSimWorld; movement, projectiles and objectives use their own native switches (sv_native_*); the match and the game's rules run in script")
	return true


## A player subclass may override the flashlight or the weapon turn, so it keeps the script ones.
func _runs(p: FcPlayerGate) -> bool:
	var script: Script = p.get_script()
	if script.resource_path == _player_path:
		return true
	var id: int = p.get(&"player_id")  # perf-lint: allow dynamic_call read by name to avoid a preload cycle; only for an overriding subclass
	if not _overridden.has(id):
		_overridden[id] = true
		GSLog.info(CHANNEL, "sv_rust_tick: player %d's flashlight and weapon turns stay in script: %s overrides FcPlayer" % [id, script.resource_path])
	return false


## [param p]'s flashlight rules as `step_roster_lamps` asks for them, once a tick.
func _lamp_rules(p: FcPlayerGate) -> PackedFloat64Array:
	var cfg := p.flashlight_cfg
	var allowed := GSFlashlightRules.allowed_on(cfg, p.get(&"flashlight_map"))  # perf-lint: allow dynamic_call declared on FcPlayer's state script, above the gate
	return PackedFloat64Array([float(allowed), float(cfg.battery), cfg.battery_seconds, cfg.recharge_seconds, cfg.restart_charge])


## After the players' turns: one world step for every flashlight due, written back to the players.
func flush(ids: PackedInt64Array, roster: Array, delta: float, tick: int, commands: Dictionary) -> void:  # perf-lint: allow untyped_array as in begin
	if not _on:
		return
	guns.run(tick, delta, commands)
	if _lamps_whole:
		var done: int = _world.call(&"step_roster_lamps", ids, roster, delta, _ask_rules)  # perf-lint: allow dynamic_call GSSimWorld cannot be named: a shell without it must still parse
		if done >= 0:
			stepped += done
			return
	var rows := PackedInt64Array()
	var due: Array[FcPlayerGate] = []
	var cfg: GSFlashlightConfig = null
	for i in range(mini(ids.size(), roster.size())):
		var p: FcPlayerGate = roster[i]
		if p == null or not p.rust_lamp_due:
			continue
		p.rust_lamp_due = false
		var id := ids[i]
		if cfg == null:
			cfg = p.flashlight_cfg
			_world.call(&"set_flashlight_rules", GSFlashlightRules.allowed_on(cfg, p.get(&"flashlight_map")), cfg.battery, cfg.battery_seconds, cfg.recharge_seconds, cfg.restart_charge)  # perf-lint: allow dynamic_call GSSimWorld cannot be named: a shell without it must still parse
		var on: bool = p.get(&"flashlight")  # perf-lint: allow dynamic_call declared on FcPlayer's state script, above the gate
		var charge: float = p.get(&"flashlight_charge")  # perf-lint: allow dynamic_call as above
		var held: Array = _lamps.get(id, [])
		if held.is_empty() or held[0] != on or held[1] != charge or held[2] != p.rust_lamp_was:
			_world.call(&"set_flashlight", id, on, charge, p.rust_lamp_was)  # perf-lint: allow dynamic_call as above
		rows.append_array([id, int(p.rust_lamp_press), int(p.rust_lamp_alive)])
		due.append(p)
	if due.is_empty():
		return
	var out: PackedFloat64Array = _world.call(&"step_flashlights", rows, delta)  # perf-lint: allow dynamic_call as above
	stepped += due.size()
	for i in range(due.size()):
		var p := due[i]
		var on := out[i * 3 + 1] != 0.0
		var charge := out[i * 3 + 2]
		p.set(&"flashlight", on)  # perf-lint: allow dynamic_call as above
		if p.flashlight_cfg.battery:
			p.set(&"flashlight_charge", charge)  # perf-lint: allow dynamic_call as above
		_lamps[rows[i * 3]] = [on, charge, p.rust_lamp_press]
