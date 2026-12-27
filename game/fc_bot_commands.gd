extends RefCounted
## The bots' intents pressed into commands by one gs-sim call ([code]GSSimBotTable.act[/code], cvar [code]bot_native_command[/code]).
## The table keeps each grenade throw and [FcBots.Mind] holds a copy, so script can carry on at any tick.
## What asks the engine or the game stays here: respawn, surf ride, an arsenal gs-sim does not know, recoil.

const FcBotTrigger := preload("fc_bot_trigger.gd")
const FcBots := preload("fc_bots.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayer := preload("fc_player.gd")
const FcRosterBots := preload("fc_roster_bots.gd")
const FcRosterSetup := preload("fc_roster_setup.gd")

## Whether gs-sim presses the bots' buttons; the same commands either way.
static var enabled := true
## Bot thinks closed here since start (the suites read it to know the native path ran).
static var native_thinks := 0
## Thinks the table declined, which the script closed.
static var script_thinks := 0

## GSSimBotTable's flags (gs-sim's gs-sim-bots/src/table.rs and decide.rs) and row sizes.
const LIMITS := 2
const MASKED := 8
const RELEASED := 16
const RECOILS := 32
const TIERED := 64
const ENGAGED := 128
const IDLE := 256
const ROOTED := 512
const ABLE := 1024
const ARMED := 2048
const SWITCHING := 4096
const HAS_BACK := 8192
const INTS := 6
const FLOATS := 7
const MADE := 12
const THROW := 7

## Whether the table's throws are the minds'; false hands them over before the next call.
var synced := false
## The loops over the bots in gs-sim (cvar bot_native_roster).
var roster := FcRosterBots.new()
## Command rows, and their bots', whose recoil numbers [method _push_left] still has to read.
var _kicked := PackedInt32Array()
var _kicked_rows := PackedInt32Array()
var _ints := PackedInt64Array()
var _floats := PackedFloat64Array()
var _at := PackedVector3Array()
var _recoil := PackedFloat64Array()
var _shared := PackedInt64Array([1, 1, 0])
# The command buttons of each intent bit (fire, crouch, jump, walk, air jump, throw, use, stranded), the attack button and the
# buttons a coast holds.
var _rules := PackedInt64Array([
	0, GSFpsCommand.BUTTON_CROUCH, GSFpsCommand.BUTTON_JUMP, GSFpsCommand.BUTTON_WALK, GSFpsCommand.BUTTON_USER_0, 0, 0, 0,
	GSWeaponCommand.BUTTON_ATTACK, 0, 0, 0, 0, 0, GSWeaponCommand.BUTTON_USE, 0,
	GSWeaponCommand.BUTTON_ATTACK, 0, 0])


## Whether [param table] presses for the bots on [param tier]'s beats. An older gs-sim has no [code]act[/code].
func ready(table: Object, tier: Object) -> bool:
	return enabled and tier != null and table.has_method(&"act")  # perf-lint: allow dynamic_call once a tick


## Closes the thinks of the [param pending] bots into [param out]; false, with nothing taken, when the table declines.
func act(table: Object, tier: Object, game: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], pending: Array[int],
		tick: int, tick_rate: float, out: Array[Array]) -> bool:
	if not synced:
		_sync(table, players, minds)
	var n := pending.size()
	_ints.resize(n * INTS)
	_floats.resize(n * FLOATS)
	_at.resize(n)
	_recoil.clear()
	_shared[0] = FcBots.think_floor
	_shared[1] = FcBots.think_floor_engaged
	_shared[2] = AwWeaponIds.thrown_slot()
	var t_after := Time.get_ticks_usec()
	var left: Variant = roster.push(players, minds, pending, tick, tick_rate)
	if left != null:
		_push_left(left, game, players, minds, pending, tick, tick_rate)
	else:
		for k in n:
			var i := pending[k]
			FcBots.steer_intent(game, players[i], minds[i], tick, tick_rate)
			_push(k, i, players[i], minds[i], tick, tick_rate)
	FcFrameProbe.add(&"bot_after", t_after)
	var t_tail := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var t_act := Time.get_ticks_usec() if FcNativePhases.timing else 0
	var got: PackedFloat64Array = table.call(&"act", tick, tick_rate, _pressed(players, minds, pending), _floats, _at, _recoil, tier, _shared)  # perf-lint: allow dynamic_call once a tick
	if got.size() < n * MADE or (got.size() - n * MADE) % THROW != 0:
		script_thinks += n
		return false
	native_thinks += n
	if t_act != 0:
		FcNativePhases.native_us[FcNativePhases.US_THINK] += Time.get_ticks_usec() - t_act
	for k in (0 if left != null and roster.ready().take(got, minds, players, pending, out) else n):
		var mind: FcBots.Mind = minds[pending[k]]
		mind.out = FcBots.pair_of(mind)
		_take(got, k * MADE, players[pending[k]], mind)
		out[pending[k]] = mind.out
	for at in range(n * MADE, got.size(), THROW):
		var mind: FcBots.Mind = minds[pending[int(got[at])]]
		mind.throw_stage = int(got[at + 1])
		mind.throw_view = Vector2(got[at + 2], got[at + 3])
		mind.throw_back = int(got[at + 4])
		mind.throw_at = int(got[at + 5])
		mind.throw_cook_from = int(got[at + 6])
	if t_tail != 0: FcFrameProbe.lap(&"ba_tail", t_tail)
	return true


## The rows [code]GSSimRosterBots.push[/code] read, and script's part of the ones in [param left], in row order: gs-sim takes the
## recoil numbers in turn.
func _push_left(left: PackedInt32Array, game: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind], pending: Array[int],
		tick: int, tick_rate: float) -> void:
	var native := roster.ready()
	_ints = native.ints()
	_floats = native.floats()
	_at = native.ats()
	var setup := FcRosterSetup.ready()
	for at in range(0, left.size(), 2):
		var k := left[at]
		var bot: FcPlayer = players[pending[k]]
		var mind: FcBots.Mind = minds[pending[k]]
		if left[at + 1] == FcRosterBots.RECOIL:
			if setup == null:
				_ints[k * INTS + 1] |= _add_recoil(bot, mind)
			else:
				_kicked.append(k)
				_kicked_rows.append(pending[k])
			continue
		if not _kicked.is_empty():
			_add_recoils(setup, players, minds)
		FcBots.steer_intent(game, bot, mind, tick, tick_rate)
		_push(k, pending[k], bot, mind, tick, tick_rate)
	if not _kicked.is_empty():
		_add_recoils(setup, players, minds)


## [method _add_recoil] for the rows in [member _kicked], in one gs-sim call ([param setup]).
func _add_recoils(setup: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	_recoil.append_array(FcRosterSetup.recoil(setup, players, minds, _kicked_rows))
	var had: PackedInt32Array = setup.firing()
	var next := 0
	for at in _kicked.size():
		if next < had.size() and had[next] == _kicked_rows[at]:
			_ints[_kicked[at] * INTS + 1] |= RECOILS
			next += 1
	_kicked.clear()
	_kicked_rows.clear()


## The rows of [method act] with each trigger as script's [code]FcBots._write[/code] holds it: a semi-automatic or burst gun lets
## go between shots, else the bot fires once and never again. The table takes a row's recoil numbers whether it fires or not.
# native-twin: GSSimRosterBots.press
func _pressed(players: Array[FcPlayer], minds: Array[FcBots.Mind], pending: Array[int]) -> PackedInt64Array:
	if roster.presses():
		return roster.ready().press(_ints, minds, players, pending)
	for k in pending.size():
		var at := k * INTS + 2
		var bits := _ints[at]
		if not FcBotTrigger.press(minds[pending[k]], players[pending[k]], bits & GSBotIntentTable.FIRE != 0):
			_ints[at] = bits & ~GSBotIntentTable.FIRE
	return _ints


## [param bot]'s recoil numbers for this call, if its gun has any: the flag that says so, else 0.
func _add_recoil(bot: FcPlayer, mind: FcBots.Mind) -> int:
	var recoil := FcBots.recoil_row(bot, FcBots.recoil_share(mind))
	_recoil.append_array(recoil)
	return 0 if recoil.is_empty() else RECOILS


## One bot's intent as row [param k], with what the arsenal says when a throw or a gun change could need it.
func _push(k: int, row: int, bot: FcPlayer, mind: FcBots.Mind, tick: int, tick_rate: float) -> void:
	var world: FcBots.World = mind.t_world
	var me: GSBotContact = mind.t_me
	var intent: GSBotIntent = mind.t_intent
	var arsenal := bot.arsenal
	world.woken.erase(bot.player_id)
	mind.far = false
	var flags := TIERED | MASKED
	if intent.state == &"dead":
		flags |= RELEASED
	if FcBots.engaged_person(world, intent):
		flags |= ENGAGED
	if FcBots.idle_intent(intent):
		flags |= IDLE
	if mind.ride != null:
		flags |= ROOTED
	var rate := 0.0
	if FcBots.coasting_on():
		flags |= LIMITS
		rate = mind.brain.settings.profile.turn_rate / tick_rate
	var slot := 0
	var throwing := mind.throw_stage != 0
	if (throwing or intent.throw) and arsenal != null and bot.is_alive():
		flags |= ABLE
		slot = arsenal.current_slot()
		if arsenal.is_switching():
			flags |= SWITCHING
		if throwing:
			if arsenal.has_slot(mind.throw_back):
				flags |= HAS_BACK
		elif FcBots._has_throwable(arsenal):
			flags |= ARMED
	if FcBots.recoil_compensation and arsenal != null and (intent.fire or throwing or intent.throw):
		flags |= _add_recoil(bot, mind)
	var i := k * INTS
	_ints[i] = row
	_ints[i + 1] = flags
	_ints[i + 2] = GSBotIntentTable.bits_of(intent)
	_ints[i + 3] = slot
	# Only a bot that drew a kit switches; one on the default loadout plays as it always has. Asked during a throw too: gs-sim
	# drops it unless the throw ends this tick, when script changes guns as well.
	_ints[i + 4] = FcBots.gun_wanted(bot, mind, world, me, intent, tick) if bot.has_meta(&"bot_loadout") else 0
	_ints[i + 5] = mind.seed
	_at[k] = me.position
	var f := k * FLOATS
	_floats[f] = intent.yaw
	_floats[f + 1] = intent.pitch
	_floats[f + 2] = intent.move.x
	_floats[f + 3] = intent.move.y
	_floats[f + 4] = me.view_yaw
	_floats[f + 5] = me.view_pitch
	_floats[f + 6] = rate


## The command and the beat at [param at] in [param got] onto [param mind] and its pair.
static func _take(got: PackedFloat64Array, at: int, bot: FcPlayer, mind: FcBots.Mind) -> void:
	var move: GSFpsCommand = mind.out[0]
	var fire: GSWeaponCommand = mind.out[1]
	move.move = Vector2(got[at], got[at + 1])
	move.yaw = got[at + 2]
	move.pitch = got[at + 3]
	move.buttons = int(got[at + 4])
	fire.slot = int(got[at + 5])
	fire.buttons = int(got[at + 6])
	fire.yaw = got[at + 7]
	fire.pitch = got[at + 8]
	mind.every = int(got[at + 9])
	bot.body_every = int(got[at + 10])
	mind.coasting = got[at + 11] != 0.0
	mind.t_me = null
	mind.t_world = null
	mind.t_intent = null


## The rules of a command and every throw under way, from script into [param table].
func _sync(table: Object, players: Array[FcPlayer], minds: Array[FcBots.Mind]) -> void:
	_rules[17] = FcBots.held_moves()
	_rules[18] = FcBots.held_fires()
	if table.has_method(&"set_sprint"):  # gs-sim API 159: a calm moving bot holds sprint
		table.call(&"set_sprint", GSFpsCommand.BUTTON_SPRINT)  # perf-lint: allow dynamic_call when the bots are handed over
	synced = bool(table.call(&"set_rules", _rules, FcBots.COOK_SEC, FcBots.THROW_GIVE_UP_SEC))  # perf-lint: allow dynamic_call when the bots are handed over
	for i in minds.size():
		if players[i] != null:
			var mind := minds[i]
			var _known: bool = table.call(&"import_throw", i, mind.throw_stage, mind.throw_view, mind.throw_back, mind.throw_at, mind.throw_cook_from)  # perf-lint: allow dynamic_call when the bots are handed over
