extends RefCounted
## The roster's weapon turns in gs-sim's GSSimWorld (`sv_rust_tick`): who is seated, one order row per player and tick,
## one native call for every turn, then the outcomes for the game to post. A player it cannot seat, a weapon with its
## own script and a tick the roster changed on keep the script turn, each reason logged once.

const FcPlayerBody := preload("fc_player_sim.gd")
const FcContent := preload("fc_content.gd")
const FcRosterGuns := preload("fc_roster_guns.gd")
const FcRustShots := preload("fc_rust_shots.gd")
const FcRustWalls := preload("fc_rust_walls.gd")
const FcGrenadeCook := preload("fc_grenade_cook.gd")
## By path: a gs-weapon below [constant GUNS_LEVEL] has no such script, and this file must still parse.
const GUNS_SCRIPT := "res://addons/gs_weapon/runtime/gs_weapon_native_world.gd"
const GUNS_LEVEL := 92
const WORLD_API := 8
const CHANNEL := &"rust_tick"
const FIRED := 44
## Ticks without a usable player state before the reason is logged; a join or leave costs one.
const WAIT_TICKS := 100
## The strike's numbers as GSSimWorld takes them: the arc (AwWeaponBash.ARC_DEGREES, halved there), rays, recoil.
const BASH_SHAPE: PackedFloat64Array = [22.0, 3.0, 0.8, 0.0]

## This tick's weapon turns may be left for [method run]; set by [method begin].
var turns_on := false
## The batched loop runs this tick, so they are ([method arm]).
var armed := false
## Native turns taken since the start, for a harness.
var turns := 0
## The shots these turns fire, and their damage.
var shots := FcRustShots.new()
## What [method run] leaves to be posted by the game, in turn order.
var post_ids := PackedInt64Array()
var post_moves: Array[GSFpsCommand] = []
var post_outcomes: Array[GSWeaponOutcome] = []

var _world: Object = null
var _guns: RefCounted = null
## The arsenals [member _guns] seated by player id, its own dictionary; null in a gs-weapon that keeps them elsewhere.
var _seated: Variant = null
var _state: Object = null
var _rate := 0
var _ads: AwAdsRules = null
var _ads_revision := -1
var _broken := ""
var _waited := 0
var _said: Dictionary[String, bool] = {}
## Who is seated, and the arsenal each player was last tried with (seated or refused).
var _players: Dictionary[int, FcPlayerBody] = {}
var _tried: Dictionary[int, GSWeaponArsenal] = {}
## This tick's orders, in the order the loop reached the players.
var _rows := PackedFloat64Array()
var _ids := PackedInt64Array()
## The whole roster as the world is bound to it.
var _bound := PackedInt64Array()
var _ordered: Array[FcPlayerBody] = []
var _moves: Array[GSFpsCommand] = []
## The tick's [code]GSSimRosterTurn[/code], which orders turns of its own; null for none.
var turn_roster: Object = null
## Ids whose turn the script takes this tick; ids that swung this tick; the native outcomes and their fired rows.
var _by_script: Dictionary[int, bool] = {}
var _bashed: Dictionary[int, bool] = {}
var _outcomes: Dictionary[int, GSWeaponOutcome] = {}
var _at: Dictionary[int, int] = {}
var _numbers: Dictionary[StringName, int] = {}
var _bash_row := PackedFloat64Array()
## settle slack, blocks fire, follows the barrel: one set for the roster, the first ordered player's.
var _rules := Vector3(-1.0, 0.0, 0.0)
var _rules_owed := true
var _roster := FcRosterGuns.new()
var _walls := FcRustWalls.new()
## The native loops of this tick ([code]GSSimRosterGuns[/code]), null while script walks the players.
var _loops: Object = null
## The game whose players these are, set before [method begin].
var game: Node = null
## What [code]look[/code] said of [member _ordered]: pairs of index and flags.
var _flags := PackedInt32Array()


func _init() -> void:
	shots._push_row = _push_state


## Before the players' turns. [param holds]: [param state] has the roster's rows in this order. Players whose
## [code]rust_lamp[/code] is off (an overriding script) are left alone.
func begin(world: Object, state: Object, holds: bool, ids: PackedInt64Array, roster: Array, tick: int) -> void:  # perf-lint: allow untyped_array the game's roster is Array[FcPlayer], which this cannot name without a preload cycle
	armed = false
	turns_on = false
	if not _broken.is_empty() or not holds or state == null:
		_waited += 1
		if _waited == WAIT_TICKS and _broken.is_empty():
			_say_once("weapon turns stay in script while the batched native tick does not run or hold every player (players not solid, FcHullGrid or FcNativeTick off, or an old gs-sim)")
		stand_down(tick)
		return
	_waited = 0
	if _guns == null and not _open(world):
		return
	if state != _state or _stale_rules():
		stand_down(tick)
	if _state == null and not _bind(state):
		return
	_loops = _roster.ready()
	if _loops != null:
		var fresh: PackedInt32Array = _loops.begin(ids, roster, _tried)
		for i in fresh:
			_seat(ids[i], roster[i])
	else:
		_begin_all(ids, roster)
	_bound = ids
	turns_on = not _players.is_empty()


## The indices into [param ids] of the players who hold a throwable or whose throw is still latched.
# native-twin: GSSimRosterGuns.throwers_of
func throwers(ids: Array[int], players: Dictionary) -> PackedInt32Array:  # perf-lint: allow untyped_array the game's players are FcPlayer, which this cannot name without a preload cycle
	var out := PackedInt32Array()
	var native := _roster.finds_throwers()
	if native != null:
		var rows: PackedInt32Array = native.throwers_of(ids, players, AwWeaponIds.thrown_slot(), FcRosterGuns.is_stock_arsenal)
		for at in range(0, rows.size(), 2):
			out.append(rows[at])
		return out
	for i in range(ids.size()):
		var player: FcPlayerBody = players[ids[i]]
		if player.nade_latch or FcGrenadeCook.in_hand(player):
			out.append(i)
	return out


func _begin_all(ids: PackedInt64Array, roster: Array) -> void:  # perf-lint: allow untyped_array as begin's
	for i in range(mini(ids.size(), roster.size())):
		var p: FcPlayerBody = roster[i]
		if p == null:
			continue
		p.rust_turn = false
		var id := ids[i]
		if p.arsenal != null and _tried.get(id) != p.arsenal:
			_seat(id, p)


## False once gs-sim or gs-weapon turned out too old for the weapon turns.
func can_run() -> bool:
	return _broken.is_empty()


## The batched loop is about to run: the seated players' turns are left for [method run]. Not under
## [member FcPlayerBody.lane_verify]: a turn taken there asks no lane, so there would be none to compare.
func arm() -> bool:
	armed = turns_on and not FcPlayerBody.lane_verify
	if armed and _loops != null:
		_loops.arm(_players)
	elif armed:
		for id: int in _players:
			_players[id].rust_turn = true
	return armed


## The script takes this seated player's turn: the lane's copy of its rig is out of date.
# hot-script: only for the wearer of a parachute
func script_turn(id: int) -> void:
	if _players.has(id):
		_guns.call(&"lane_stale", id)  # perf-lint: allow dynamic_call the exporter is loaded by path; only for a parachute


## A player's body and head are done: its weapon turn waits for [method run].
func order(id: int, player: FcPlayerBody, move: GSFpsCommand) -> void:
	_take_waiting()
	var cmd := player._command
	var at := _rows.size()
	_rows.resize(at + 10)
	_rows[at] = id
	_rows[at + 1] = cmd.buttons
	_rows[at + 2] = cmd.slot
	_rows[at + 3] = float(player.controller.state.sprinting)
	# Always given: the state's own pitch column is not written by the native tick.
	_rows[at + 4] = 1.0
	_rows[at + 5] = cmd.yaw
	_rows[at + 6] = cmd.pitch
	_rows[at + 7] = player._late_behind_now
	_rows[at + 8] = -1.0
	_rows[at + 9] = -1.0
	_ids.append(id)
	_ordered.append(player)
	_moves.append(move)


## [method order] for the turns gs-sim ordered itself ([code]GSSimRosterLeave.orders[/code]).
func take_orders(orders: Array) -> void:
	_take_waiting()
	_add_orders(orders)


## Turns [member turn_roster] ordered since the last one: every later order comes after them.
func _take_waiting() -> void:
	if turn_roster != null:
		_add_orders(turn_roster.orders())


func _add_orders(orders: Array) -> void:
	if orders.is_empty():
		return
	_rows.append_array(orders[0])
	_ids.append_array(orders[1])
	_ordered.append_array(orders[2])
	_moves.append_array(orders[3])


## After every player has moved: all weapon turns in one call. The game then posts [member post_outcomes].
func run(tick: int, delta: float, commands: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own command table
	_take_waiting()
	turn_roster = null
	shots.forget()
	post_ids.clear()
	post_moves.clear()
	post_outcomes.clear()
	if not armed:
		# The loop ran unbatched, so the script took every turn.
		if turns_on:
			for id: int in _players:
				_guns.call(&"lane_stale", id)  # perf-lint: allow dynamic_call the exporter is loaded by path; only on an unbatched tick
		return
	armed = false
	if _ids.is_empty() and _players.is_empty():
		return
	_by_script.clear()
	_bashed.clear()
	_outcomes.clear()
	_at.clear()
	if _send():
		_take_turns(tick, delta, commands)
	else:
		for id in _ids:
			_by_script[id] = true
	if _loops != null:
		var left := _roster.finish(game, _ids, _ordered, _moves, tick, _by_script, _outcomes)
		turns += _ids.size() - left.size()
		FcRosterGuns.ended += _ids.size() - left.size()
		for i in left:
			_finish(_ids[i], _ordered[i], _moves[i], tick)
	else:
		for i in range(_ids.size()):
			_finish(_ids[i], _ordered[i], _moves[i], tick)
	_forget_orders()


## Hands every seated player back to the script, with the rig state its next script turn starts from.
func stand_down(_tick: int) -> void:
	_forget_orders()
	_state = null
	_tried.clear()
	_roster.clear()
	if _players.is_empty():
		return
	for id: int in _players:
		var p := _players[id]
		if not is_instance_valid(p):
			continue
		p.rust_turn = false
		if p.weapons != null and p.arsenal != null:
			p.weapons._keep_previous(p._command)
			p.weapons._charge_started = p.arsenal._charge_started
			p.weapons._trigger_down = p._command.is_pressed(GSWeaponCommand.BUTTON_ATTACK)
	_players.clear()
	_guns.call(&"clear")  # perf-lint: allow dynamic_call the exporter is loaded by path; only when the roster changed


func _forget_orders() -> void:
	_rows.clear()
	_ids.clear()
	_ordered.clear()
	_moves.clear()


func _open(world: Object) -> bool:
	if ClassDB.class_get_integer_constant(&"GSSimWorld", &"API") < WORLD_API:
		_broken = "GSSimWorld's API is below %d" % WORLD_API
	elif GSAddonApi.build_level("gs_weapon") < GUNS_LEVEL or not ResourceLoader.exists(GUNS_SCRIPT):
		_broken = "gs-weapon's API is below %d" % GUNS_LEVEL
	else:
		_world = world
		_new_guns()
	if _broken.is_empty():
		_walls.open(_world)
		_world.call(&"set_wall_barrel", _wall)  # perf-lint: allow dynamic_call once a match; gs-sim is reached by name
		GSLog.info(CHANNEL, "sv_rust_tick: weapon turns run in GSSimWorld")
		shots.open(_world)
		shots.bind(_guns)
		return true
	GSLog.info(CHANNEL, "sv_rust_tick: weapon turns stay in script: %s" % _broken)
	return false


## A fresh exporter: definitions go over again.
func _new_guns() -> void:
	_guns = (load(GUNS_SCRIPT) as GDScript).new()
	_seated = _guns.get(&"_arsenals")
	if not _guns.call(&"open", _world):  # perf-lint: allow dynamic_call the exporter is loaded by path; once a match
		_broken = "the gs-weapon exporter refused this gs-sim"
	_guns.set(&"rig_out", _rig_out)
	_guns.set(&"rig_in", _rig_in)
	var defs: RefCounted = _guns.get(&"defs")  # perf-lint: allow dynamic_call as above
	defs.set(&"extend", _extend)
	_bash_row.clear()
	_rules_owed = true


## The numbers every seated player shares have changed (a tuning console, a new tick rate): all go over again.
func _stale_rules() -> bool:
	for id: int in _players:
		var p := _players[id]
		return is_instance_valid(p) and (p._tick_rate != _rate or p.ads_rules != _ads or (_ads != null and _ads.revision != _ads_revision))
	return false


func _bind(state: Object) -> bool:
	_new_guns()
	if not _broken.is_empty():
		return false
	if not _world.call(&"bind_players", state):  # perf-lint: allow dynamic_call when the roster changed; gs-sim is reached by name
		_say_once("GSSimWorld refused the player state: weapon turns stay in script")
		return false
	_state = state
	_ads = null
	shots.bind(_guns)
	return true


func _seat(id: int, p: FcPlayerBody) -> void:
	var rig := p.weapons
	if rig == null or not p.arsenal._ready_for_use:
		return
	_tried[id] = p.arsenal
	if _players.has(id):
		_players.erase(id)
		_guns.call(&"unseat", id)  # perf-lint: allow dynamic_call when a player got another arsenal
	if not p.rust_lamp:
		return
	if rig.role != AwWeaponRig.Role.SERVER:
		_say_once("a player with a view (a listen host) keeps the script weapon turn")
		return
	if rig._bash == null or not rig.allow_bash:
		_say_once("a rig without a bash keeps the script weapon turn")
		return
	if _players.is_empty():
		_ads = p.ads_rules
		_rate = p._tick_rate
	elif p.ads_rules != _ads or p._tick_rate != _rate:
		_say_once("a player with its own sights rules keeps the script weapon turn")
		return
	_players[id] = p
	if not _guns.call(&"seat", id, p.arsenal):  # perf-lint: allow dynamic_call when a player got another arsenal
		_players.erase(id)


## Everything the turns read that changed since the last tick. False: GSSimWorld refused the rules.
func _send() -> bool:
	_flags.clear()
	if _loops != null:
		_flags = _loops.look(_ordered)
		for at in range(0, _flags.size(), 2):
			if (_flags[at + 1] & FcRosterGuns.DIRTY) != 0:
				_push_state(_ordered[_flags[at]])
	else:
		for p in _ordered:
			_push_state(p)
	var defs: RefCounted = _guns.get(&"defs")  # perf-lint: allow dynamic_call twice a tick, not per player; loaded by path
	var strike := -1
	if not _ordered.is_empty():
		strike = defs.call(&"type_of", _ordered[0].weapons._bash._strike_type())  # perf-lint: allow dynamic_call as above
		_walls.prepare(_ordered[0])
	shots.prepare()
	_guns.call(&"refresh")  # perf-lint: allow dynamic_call as above
	shots.seat(_bound, _ordered[0].controller.tunables if not _ordered.is_empty() else null)
	if _ads != null:
		_ads_revision = _ads.revision
	if not _screen_native():
		_screen_all()
	_screen_grenades()
	if _rules_owed and not _ordered.is_empty():
		_rules_owed = false
		if not _world.call(&"set_turn_rules", _turn_rules(strike)):  # perf-lint: allow dynamic_call when a rule changed
			_broken = "GSSimWorld refused the turn rules"
			GSLog.warn(CHANNEL, "sv_rust_tick: weapon turns go back to script: %s" % _broken)
			return false
	return true


## The motor's row of a state a script wrote.
func _push_state(p: FcPlayerBody) -> void:
	var state := p.controller.state
	var motor := p.controller.motor
	if state.batch_dirty and motor.batch_slot >= 0 and motor.batch_slot_state == state:
		motor.batch_slot_owner.slot_push(motor.batch_slot, state._f)
		# The row is the state now, so the mark goes: a state left marked never told gs-sim of a later write, and after a map
		# change (a new motor, the row kept) the snapshots and the rewind held the old place for good.
		state.batch_dirty = false
		motor.batch_slot_position = state.position
		motor.batch_slot_velocity = state.velocity


## Leaves the turns gs-sim cannot take to script: unseated players and those with other sprint rules than the first.
func _screen_all() -> void:
	for i in range(_ids.size()):
		var p := _ordered[i]
		var tune := p.controller.tunables
		var rules := Vector3(p.fire_settle_slack_ticks, float(not tune.sprint_can_shoot), float(tune.sprint_shot_follows_barrel))
		if i == 0 and rules != _rules:
			_rules = rules
			_rules_owed = true
		if rules != _rules:
			_say_once("players with other sprint rules than the first keep the script weapon turn")
			_by_script[_ids[i]] = true
		elif not _guns.call(&"has", _ids[i]):  # perf-lint: allow dynamic_call loaded by path; a dictionary lookup
			_by_script[_ids[i]] = true


## A grenade in hand is cooked by script ([code]FcGrenadeCook[/code]), its freeze included, so script keeps the arsenal.
# native-twin: GSSimRosterGuns.throwers
func _screen_grenades() -> void:
	if _loops != null and _roster.finds_throwers() != null:
		var rows: PackedInt32Array = _loops.throwers(_ordered, AwWeaponIds.thrown_slot(), FcRosterGuns.is_stock_arsenal)
		for at in range(0, rows.size(), 2):
			if (rows[at + 1] & FcRosterGuns.IN_HAND) != 0:
				_by_script[_ids[rows[at]]] = true
		return
	for i in range(_ids.size()):
		if FcGrenadeCook.in_hand(_ordered[i]):
			_by_script[_ids[i]] = true


## [method _screen_all] off what [member _flags] says; false when script has to look itself.
func _screen_native() -> bool:
	if _loops == null or _seated == null or _ordered.is_empty():
		return false
	if _flags.size() > 0 and _flags[0] == 0 and (_flags[1] & FcRosterGuns.OTHER_RULES) != 0:
		return false
	var rules: Vector3 = _loops.rules()
	if rules != _rules:
		_rules = rules
		_rules_owed = true
	for at in range(0, _flags.size(), 2):
		if (_flags[at + 1] & FcRosterGuns.OTHER_RULES) != 0:
			_say_once("players with other sprint rules than the first keep the script weapon turn")
			_by_script[_ids[_flags[at]]] = true
	var gone: PackedInt64Array = _loops.unseated(_ids, _seated)
	for id in gone:
		_by_script[id] = true
	return true


func _turn_rules(strike: int) -> Dictionary:
	var out := {"settle_slack": int(_rules.x), "sprint_blocks_aim": false, "sprint_blocks_fire": _rules.y != 0.0,  # perf-lint: allow alloc when a rule changed
		"sprint_shot_follows_barrel": _rules.z != 0.0}
	if not _bash_row.is_empty():
		out["bash"] = PackedFloat64Array([_bash_row[0], _bash_row[1], _bash_row[2], strike,  # perf-lint: allow alloc when a rule changed
			BASH_SHAPE[0], BASH_SHAPE[1], BASH_SHAPE[2], BASH_SHAPE[3]])
	return out


func _take_turns(tick: int, delta: float, commands: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own command table
	shots.claims(_rows, 10, commands, tick)
	_world.call(&"set_orders", _rows)  # perf-lint: allow dynamic_call once a tick for the roster; gs-sim is reached by name
	var out := PackedInt64Array()
	if _loops != null:
		out = _loops.left_out(_players, _ids, _by_script)
	else:
		for id: int in _players:
			if _by_script.has(id) or not _ids.has(id):
				out.append(id)
	if not out.is_empty():
		_world.call(&"sit_out", out)  # perf-lint: allow dynamic_call as above
	if _loops != null:
		for at in range(0, _flags.size(), 2):
			if (_flags[at + 1] & FcRosterGuns.FIRED) != 0:
				_settle(_ids[_flags[at]], _ordered[_flags[at]])
	else:
		for i in range(_ids.size()):
			if _ordered[i].fire_weapon > 0:
				_settle(_ids[i], _ordered[i])
	var owed: PackedInt64Array = _world.call(&"turns", tick, delta)  # perf-lint: allow dynamic_call as above
	_undo_regen(_world.call(&"healed"))  # perf-lint: allow dynamic_call as above
	_guns.call(&"read_back")  # perf-lint: allow dynamic_call as above
	_guns.call(&"raise_events")  # perf-lint: allow dynamic_call as above
	_guns.call(&"outcomes", _world.call(&"fired"), _outcomes, _at)  # perf-lint: allow dynamic_call as above
	for id in owed:
		_by_script[id] = true
	var left: PackedInt64Array = _world.call(&"scripted")  # perf-lint: allow dynamic_call as above
	for i in range(0, left.size(), 2):
		_by_script[left[i]] = true
	shots.fired(_outcomes, _at, _by_script)
	var sights: PackedFloat64Array = _world.call(&"sights")  # perf-lint: allow dynamic_call as above
	if _loops != null:
		_loops.sights(sights, _players, _by_script)
		return
	for i in range(0, sights.size(), 4):
		var p: FcPlayerBody = _players.get(int(sights[i]))
		if p == null or _by_script.has(int(sights[i])):
			continue
		p.weapons._aim_ticks = int(sights[i + 1])
		p.weapons._ads_progress = sights[i + 2]
		p.weapons._ads_move = sights[i + 3]


## The world's turn regenerates the bound row too, after the player's own turn did ([method FcPlayerRow.step_regen]): the row goes
## back to the health node's value before a shot reads it, or everyone would heal twice a tick. [param healed]: id and health.
func _undo_regen(healed: PackedFloat64Array) -> void:
	for i in range(0, healed.size(), 2):
		var p: FcPlayerBody = _players.get(int(healed[i]))
		if p != null and p.state_row != null:
			p.state_row.push_vitals()


## The weapon the shooter's client fired: natively as in the script, only where the arsenal can settle one in hand.
func _settle(id: int, p: FcPlayerBody) -> void:
	if not p._command.is_pressed(GSWeaponCommand.BUTTON_ATTACK) or not p.arsenal.has_method(&"settle_in_hand"):  # perf-lint: allow dynamic_call once per fired shot; the pinned gs-weapon may not have it
		return
	var number: int = _numbers.get(FcContent.weapon_at(p.fire_weapon), -1)
	if number >= 0:
		_world.call(&"set_fired_with", id, number)  # perf-lint: allow dynamic_call once per fired shot


func _finish(id: int, p: FcPlayerBody, move: GSFpsCommand, tick: int) -> void:
	var outcome: GSWeaponOutcome = null
	if _by_script.has(id):
		outcome = p.owed_turn(tick)
		_guns.call(&"lane_stale", id)  # perf-lint: allow dynamic_call only for a turn the script took
	else:
		turns += 1
		p.fire_weapon = 0
		p._late_behind_now = 0
		var rig := p.weapons
		rig._last_tick = tick
		if rig._previous_command == null:
			rig._keep_previous(p._command)
		else:
			rig._previous_command.buttons = p._command.buttons
			rig._previous_command.slot = p._command.slot
		outcome = _outcomes.get(id)
		if outcome != null and outcome.used:
			_use(id, p, outcome)
	if outcome == null:
		if not p.health.is_protected(tick):
			return
		outcome = GSWeaponOutcome.new()
	post_ids.append(id)
	post_moves.append(move)
	post_outcomes.append(outcome)


## What the arsenal and the rig say when a weapon is used. The rig counts the use, and gs-sim already has.
func _use(id: int, p: FcPlayerBody, outcome: GSWeaponOutcome) -> void:
	var rig := p.weapons
	var seq := rig.fire_seq
	var kind := rig.fire_kind
	var bash := _bashed.has(id)
	if bash:
		var def := p.arsenal.current_def()
		outcome.add_event({"event": "bash", "weapon": String(def.id) if def != null else ""})  # perf-lint: allow all once per strike
	else:
		if outcome.kind == GSWeaponOutcome.KIND_SHOT and _at.has(id):
			var row: PackedFloat64Array = _world.call(&"fired")  # perf-lint: allow dynamic_call once per shot; gs-sim is reached by name
			var at := _at[id]
			for shot in outcome.shots:
				shot.set_meta(&"ads_progress", row[at + 27])
				shot.set_meta(&"quickscope", row[at + 28] != 0.0)
		p.arsenal.used.emit(outcome)
	rig._record_use(outcome)
	rig.fire_seq = seq
	rig.fire_kind = kind
	if bash:
		rig.bashed.emit(outcome)


## The rig's own clocks, columns 14 to 22 of a GSSimWorld clock row, before the arsenal goes over.
func _rig_out(id: int, clocks: PackedFloat64Array) -> PackedFloat64Array:
	var p := _players[id]
	var rig := p.weapons
	clocks[14] = rig._previous_command.buttons if rig._previous_command != null else 0
	clocks[15] = rig._aim_ticks
	clocks[16] = rig._bash_ready_tick
	clocks[17] = rig.fire_seq
	clocks[18] = rig.fire_kind
	clocks[19] = rig._ads_progress
	clocks[20] = rig._ads_move
	clocks[21] = p._switch_seen_tick
	clocks[22] = p._switch_seen_from
	var defs: RefCounted = _guns.get(&"defs")  # perf-lint: allow dynamic_call loaded by path; only when a script wrote to an arsenal
	_walls.send(id, rig, p.arsenal, defs.get(&"index_by_def"))  # perf-lint: allow dynamic_call as above
	return clocks


func _rig_in(id: int, clocks: PackedFloat64Array) -> void:
	var p := _players[id]
	var rig := p.weapons
	if int(clocks[16]) != rig._bash_ready_tick:
		_bashed[id] = true
		rig._bash_ready_tick = int(clocks[16])
	rig.fire_seq = int(clocks[17])
	rig.fire_kind = int(clocks[18])
	p._switch_seen_tick = int(clocks[21])
	p._switch_seen_from = int(clocks[22])


## fc-weapons' part of a definition row: the sights, the barrel in a sprint and at a wall, the strike.
func _extend(def: GSWeaponDef, row: Dictionary) -> void:
	if not _numbers.has(def.id):
		_numbers[def.id] = _numbers.size() + 1
	row["id"] = _numbers[def.id]
	var art: AwWeaponVisual = AwWeaponArtTable.table().get(def.id, null)
	if _ads != null and def.tuning is GSWeaponBallistics:
		_ads.set_def_row(def.id, def.params.get("ads"))
		if _ads.enabled_for(def.id) and (art == null or art.aim_enabled):
			row["ads"] = PackedFloat64Array([_ads.aim_time_for(def.id, art.aim_time if art != null else 0.16),
				_ads.move_speed_for(def.id), _ads.spread_for(def.id), _ads.recoil_for(def.id),
				_ads.quickscope_fire_min_for(def.id), float(art != null and art.aim_scoped)])
	if art != null:
		var rot: Vector3 = art.sprint_rotation if art.sprint_rotation.is_finite() else AwWeaponArtTable.sprint_view(art.pose)[1]
		row["sprint_barrel"] = Basis.from_euler(Vector3(deg_to_rad(rot.x), deg_to_rad(rot.y), deg_to_rad(rot.z))) * Vector3.FORWARD
		row["wall_barrel"] = _ads != null and _ads.wall_shot_for(def.id)
		var wall := _walls.row(_ads, def.id) if row["wall_barrel"] else PackedFloat64Array()
		if not wall.is_empty():
			row["wall_row"] = wall
	if not AwWeaponBash.can_bash(def):
		return
	var bash := PackedFloat64Array([def.param_float(&"bash_damage", 40.0), def.param_float(&"bash_reach", 1.9),
		maxi(1, def.param_int(&"bash_cooldown_ticks", 51))])
	if _bash_row.is_empty():
		_bash_row = bash
		_rules_owed = true
	row["can_bash"] = bash == _bash_row
	if bash != _bash_row:
		_say_once("%s cannot bash natively: GSSimWorld takes one strike for every weapon" % def.id)


## Where the hands turn a barrel at a wall, in the view's space; zero for no wall in front. Asked inside the turns.
func _wall(id: int, weapon: int, origin: Vector3, direction: Vector3, speed: float, sights: float, strafe: float) -> Vector3:
	var p: FcPlayerBody = _players.get(id)
	if p == null:
		return Vector3.ZERO
	var defs: RefCounted = _guns.get(&"defs")  # perf-lint: allow dynamic_call loaded by path; only for a weapon that follows a wall
	var def: GSWeaponDef = (defs.get(&"defs") as Array)[weapon]  # perf-lint: allow dynamic_call as above
	var art: AwWeaponVisual = AwWeaponArtTable.table().get(def.id, null)
	if art == null:
		return Vector3.ZERO
	var turn := p.weapons.wall_barrel(origin, direction, art, speed, sights, strafe)
	return Vector3.ZERO if turn == Basis.IDENTITY else turn * Vector3.FORWARD


func _say_once(what: String) -> void:
	if not _said.has(what):
		_said[what] = true
		GSLog.info(CHANNEL, "sv_rust_tick: %s" % what)
