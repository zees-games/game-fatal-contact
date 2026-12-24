extends RefCounted

## One player's row in gs-sim's resident table (`GSSimPlayerState`): team, vitals, heights and held weapon, written on change and
## never copied per tick (GSHealth signals, [signal GSWeaponArsenal.held_changed], the team setter, [method push_vitals]).
## The motor's row joins by [member GSFpsMotor.batch_key]; [FcNativeTick] binds and releases it.

const FcContent := preload("fc_content.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const CLASS := &"GSSimPlayerState"
const TICK_CLASS := &"GSSimServerTick"
## `GSSimServerTick`'s level with `state` and `begin_state`.
const TICK_API := 8
## gs-player-controller's level with [member GSFpsMotor.batch_key].
const GSPC_LEVEL := 69
## gs-weapon's level with [signal GSWeaponArsenal.held_changed].
const GSW_LEVEL := 80
## gs-weapon's level with [code]GSWeaponArsenal.cooling_clock[/code].
const GSW_CLOCK_LEVEL := 86
## gs-combat's level with [code]GSHealth.protection_changed[/code].
const GSC_GUARD_LEVEL := 11
const COL_TEAM := 0
const COL_EYE_HEIGHT := 6
const COL_AIM_HEIGHT := 7
const COL_WEAPON := 9
## The chest a bot aims at on a 1.8 m body (`FcBotsWorld.CHEST`).
const CHEST := 1.25
## `GSWeaponArsenal`'s lanes, which an older gs-weapon does not name.
const LANE_IDLE := 1
const LANE_COOL := 2

static var _checked := false
static var _ok := false

var slot: int = -1
var _table: Object = null
var _health: GSHealth = null
var _arsenal: GSWeaponArsenal = null
var _motor: GSFpsMotor = null
## Written last, so a signal that changed nothing here makes no native call.
var _weapon: int = -1
## The command last written ([method push_hands]); -2: none yet.
var _buttons: int = -2
var _wanted: int = 0
var _prev: int = -1
var _cool := false
## [code]GSWeaponArsenal.lane_push[/code], bound by name: an older gs-weapon has none and [code]FcLanePass[/code] never asks.
var _lane_push := Callable()
## The weapon lane [code]FcLanePass[/code] answered for [member lane_tick] (gs-weapon's LANE_*; -1 ask the script).
var lane: int = -1
var lane_tick: int = -1
## Moves when the weapon's row or the command does ([method push_hands]).
var hands_rev: int = 0
## [member hands_rev] and the tick of the weapon's last joined or lent idle tick ([method idled]).
var _idle_rev: int = -1
var _idle_tick: int = -1
## [code]GSWeaponArsenal.idle_lend[/code], [code]idle_lent[/code] and [code]idle_recall[/code], bound by name (gs-weapon
## 82); [code]FcSpreadPass[/code] asks for the level before the first two are called.
var _lend := Callable()
var _lent := Callable()
var _recall := Callable()
## [code]GSWeaponArsenal.cooling_lend[/code], [code]cooling_lent[/code] and [code]cooling_lent_tick[/code] (gs-weapon 83).
var _cool_lend := Callable()
var _cool_lent := Callable()
var _cool_tick := Callable()
## [code]GSWeaponArsenal.cooling_clock[/code] (gs-weapon 86; invalid before it): the first tick [member _cool_tick] has
## work on the loan now out, as answered at [member _cool_rev] of [member hands_rev].
var _cool_clock := Callable()
var _cool_until: int = 0
var _cool_rev: int = -1
## Cooling ticks that made no arsenal call, for the parity suite.
static var clock_skips: int = 0
## Whether gs-sim holds this player's regeneration rules and [method step_regen] may stand in for [method GSHealth.tick].
var owns_regen := false
## The first tick a step is due on as the row stands; asked again after every write to it.
var regen_at: int = 0
## Set once by [code]FcWalkRows[/code] when the library and gs-weapon hold what its answers need: the cooling clock is pushed too.
static var resident := false
## Whether the walk's gate must be worked out again before gs-sim may answer this player's turn, and the tunables'
## revision it was worked out for.
var gate_stale := true
var gate_rev: int = -1
## cvar sv_native_guard: 1 leaves the guard to [code]GSHealth.protection_changed[/code], 0 also compares it each tick.
static var guard_on_write := true
## Whether the health node tells this row of its protection.
var guard_linked := false
var _guard_told := false
var _guard_on := false
var _guard_until: int = -1


## Whether gs-sim, gs-player-controller and gs-weapon have what a resident row needs; what is missing is said once.
static func available() -> bool:
	if not _checked:
		_checked = true
		_ok = _build_status()
	return _ok


static func _build_status() -> bool:
	var missing: Array[String] = []
	if not ClassDB.class_exists(CLASS):
		missing.append("class %s" % CLASS)
	else:
		for col: Array in [[&"COL_TEAM", COL_TEAM], [&"COL_EYE_HEIGHT", COL_EYE_HEIGHT], [&"COL_AIM_HEIGHT", COL_AIM_HEIGHT], [&"COL_WEAPON", COL_WEAPON]]:
			var have: int = ClassDB.class_get_integer_constant(CLASS, col[0])
			if have != col[1]:
				missing.append("%s.%s %d (have %d)" % [CLASS, col[0], col[1], have])
	var api: int = ClassDB.class_get_integer_constant(TICK_CLASS, &"API") if ClassDB.class_exists(TICK_CLASS) else 0
	if api < TICK_API:
		missing.append("%s API %d (have %d)" % [TICK_CLASS, TICK_API, api])
	var gspc := GSAddonApi.build_level("gs_player_controller")
	if gspc < GSPC_LEVEL:
		missing.append("gs_player_controller level %d (have %d)" % [GSPC_LEVEL, gspc])
	var gsw := GSAddonApi.build_level("gs_weapon")
	if gsw < GSW_LEVEL:
		missing.append("gs_weapon level %d (have %d)" % [GSW_LEVEL, gsw])
	if not missing.is_empty():
		push_warning("FcPlayerRow: the resident player state needs %s; the script packs the players' rows each tick instead" % ", ".join(missing))  # check-logging: allow push_warning
		return false
	return true


## Whether this row is [param health]'s and [param motor]'s in [param table].
func is_for(table: Object, health: GSHealth, motor: GSFpsMotor) -> bool:
	return slot >= 0 and _table == table and _health == health and _motor == motor


## Takes player [param id]'s row in [param table], writes every value and follows the changes from here on.
func bind(table: Object, id: int, team: int, health: GSHealth, arsenal: GSWeaponArsenal, motor: GSFpsMotor) -> void:
	release()
	_table = table
	_health = health
	_arsenal = arsenal
	_motor = motor
	slot = table.add(id)
	push_team(team)
	push_heights()
	owns_regen = FcNativeVitals.available()
	if owns_regen:
		# By name: an older gs-combat has no regen_changed.
		var _r := health.connect(&"regen_changed", push_regen)
		push_regen()
	else:
		push_vitals()
	push_weapon()
	# By name: an older gs-player-controller or gs-weapon must still parse this file and take the script's rows.
	motor.set(&"batch_key", slot)  # perf-lint: allow dynamic_call once per bind; an older gs-player-controller has no batch_key
	var _c := health.damaged.connect(_on_damage)
	_c = health.died.connect(_on_damage)
	_c = health.healed.connect(_on_healed)
	_c = health.revived.connect(push_vitals)
	_c = health.armour_changed.connect(_on_armour)
	_c = arsenal.connect(&"held_changed", push_weapon)
	_lane_push = Callable(arsenal, &"lane_push")
	_lend = Callable(arsenal, &"idle_lend")
	_lent = Callable(arsenal, &"idle_lent")
	_recall = Callable(arsenal, &"idle_recall")
	_cool_lend = Callable(arsenal, &"cooling_lend")
	_cool_lent = Callable(arsenal, &"cooling_lent")
	_cool_tick = Callable(arsenal, &"cooling_lent_tick")
	_cool_clock = Callable(arsenal, &"cooling_clock") if GSAddonApi.build_level("gs_weapon") >= GSW_CLOCK_LEVEL else Callable()
	_cool_rev = -1
	_buttons = -2
	lane_tick = -1
	_idle_rev = -1
	gate_stale = true
	_guard_told = false
	guard_linked = GSAddonApi.build_level("gs_combat") >= GSC_GUARD_LEVEL
	if guard_linked:
		# By name: an older gs-combat has no protection_changed. Connected whatever the cvar says, so turning it on misses nothing.
		_c = health.connect(&"protection_changed", push_guard)
		push_guard()


## Gives the row back and stops following the player (who may be leaving the tree).
func release() -> void:
	if slot < 0:
		return
	if is_instance_valid(_health):
		_health.damaged.disconnect(_on_damage)
		_health.died.disconnect(_on_damage)
		_health.healed.disconnect(_on_healed)
		_health.revived.disconnect(push_vitals)
		_health.armour_changed.disconnect(_on_armour)
		if owns_regen:
			_health.disconnect(&"regen_changed", push_regen)
		if guard_linked:
			_health.disconnect(&"protection_changed", push_guard)
	if is_instance_valid(_arsenal):
		_arsenal.disconnect(&"held_changed", push_weapon)
		# Before the row goes: a lent spread state comes back from it.
		recall_spread()
	_motor.set(&"batch_key", -1)  # perf-lint: allow dynamic_call once per release; an older gs-player-controller has no batch_key
	var _r: bool = _table.remove(slot)
	slot = -1
	owns_regen = false
	guard_linked = false
	_weapon = -1
	_lane_push = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	_lend = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	_lent = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	_recall = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	_cool_lend = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	_cool_lent = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	_cool_tick = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	_cool_clock = Callable()  # perf-lint: allow dynamic_call once per release, drops the reference
	lane_tick = -1
	_table = null
	_health = null
	_arsenal = null
	_motor = null


func push_team(team: int) -> void:
	if slot >= 0:
		var _w: bool = _table.write(slot, COL_TEAM, float(team))


## The eye and aim heights of the body in play ([method FcPlayerTunables.configure_body]).
func push_heights() -> void:
	if slot >= 0:
		var _w: bool = _table.write(slot, COL_EYE_HEIGHT, FcPlayerTunables.eye_height_m())
		_w = _table.write(slot, COL_AIM_HEIGHT, CHEST * FcPlayerTunables.stand_height_m() / 1.8)


## The health node's values; call it after writing one of them directly (its own methods signal the change).
func push_vitals() -> void:
	if slot >= 0:
		var _w: bool = _table.write_vitals(slot, _health.alive, _health.health, _health.max_health, _health.armour, _health.last_damage_tick)
		if owns_regen:
			regen_at = _table.regen_at(slot)


## The regeneration rules, then the vitals: the max health is one of them.
func push_regen() -> void:
	if owns_regen:
		var _w: bool = _table.write_regen(slot, _health.regen_per_second, _health.call(&"regen_delay_ticks"), _health.regen_ceiling)  # perf-lint: allow dynamic_call on a rule change; an older gs-combat has no regen_delay_ticks
		push_vitals()


## [method GSHealth.tick] for a tick at or past [member regen_at]: gs-sim steps the row and the node takes its health.
func step_regen(tick: int, delta: float) -> void:
	FcNativeVitals.steps += 1
	var health: float = _table.step_regen(slot, tick, delta)
	if health > _health.health:
		# Its healed signal pushes the vitals, which asks for the next due tick.
		_health.call(&"regen_to", health)  # perf-lint: allow dynamic_call only while a player regenerates; an older gs-combat has no regen_to
	else:
		regen_at = _table.regen_at(slot)


func push_weapon() -> void:
	if slot < 0:
		return
	var weapon := FcContent.weapon_index(_arsenal.current_def().id) if _arsenal.current_def() != null else 0
	if weapon != _weapon:
		_weapon = weapon
		var _w: bool = _table.write(slot, COL_WEAPON, float(weapon))
		# The walk's gate reads the weapon up: a grenade shuts it (FcGrenadeCook.in_hand).
		gate_moved()


## The weapon's row and the command [param fire] its next tick runs, each written only when it changed. [param cooling]:
## whether the host takes the cooling lane at all.
func push_hands(weapons: AwWeaponRig, fire: GSWeaponCommand, cooling: bool) -> void:
	# The first push of a bind: a server rig with no view model draws nothing from a reload's ticks (gs-weapon 84).
	if _buttons == -2:
		_arsenal.set(&"clock_waits", weapons.role == AwWeaponRig.Role.SERVER and weapons.view_model() == null)  # perf-lint: allow dynamic_call once per bind; an older gs-weapon has no clock_waits
	var moved: bool = _lane_push.call(_table, slot, _buttons == -2)  # perf-lint: allow dynamic_call one call per player tick; gs-weapon 81 may be absent
	if push_command(weapons, fire, cooling) or moved:
		hands_rev += 1


## [method push_hands]' other half: writes the command [param fire] when it is not the one written last; true when it did.
func push_command(weapons: AwWeaponRig, fire: GSWeaponCommand, cooling: bool) -> bool:
	var buttons := fire.buttons
	var previous: GSWeaponCommand = weapons._previous_command
	var prev := previous.buttons if previous != null else -1
	var cool := cooling and weapons.role == AwWeaponRig.Role.SERVER and (buttons & weapons.ads_button) == 0
	if buttons == _buttons and fire.slot == _wanted and prev == _prev and cool == _cool:
		return false
	_buttons = buttons
	_wanted = fire.slot
	_prev = prev
	_cool = cool
	var _w: bool = _table.write_command(slot, buttons, fire.slot, prev, cool)
	return true


## [method push_hands] for a gs-weapon that tells the table of its changes (level 88): the command alone.
func push_told(weapons: AwWeaponRig, fire: GSWeaponCommand, cooling: bool) -> void:
	if _buttons == -2:
		push_hands(weapons, fire, cooling)
	elif push_command(weapons, fire, cooling):
		hands_rev += 1


## The weapon's row again, after gs-weapon told the table it changed.
func push_stale() -> void:
	if _buttons != -2:
		var _m: bool = _lane_push.call(_table, slot, true)  # perf-lint: allow dynamic_call only after a change; an older gs-weapon tells nothing
		hands_rev += 1


## Something the walk's gate is worked out from changed: gs-sim answers this player's turn no more until it is written again.
func gate_moved() -> void:
	if gate_stale or slot < 0:
		return
	gate_stale = true
	var _w: bool = _table.write_gate(slot, 0, 1.0, 0.0, -1, 0)


## The gate as [code]FcWalkRows[/code] worked it out, for the tunables' revision [param rev].
func push_gate(flags: int, ratio: float, depth: float, hull: int, map: int, rev: int) -> void:
	gate_stale = false
	gate_rev = rev
	var _w: bool = _table.write_gate(slot, flags, ratio, depth, hull, map)


## The health node's protection, written when it is not what was written last: on its signal, and
## each tick for a node that has none (plain fields, set anywhere) or with [member guard_on_write] off.
func push_guard() -> void:
	var on := _health.invulnerable
	var until := _health.invulnerable_until_tick
	if _guard_told and on == _guard_on and until == _guard_until:
		return
	_guard_told = true
	_guard_on = on
	_guard_until = until
	var _w: bool = _table.write_guard(slot, on, until)


## The lane gs-sim answered for [param tick] when it was asked about [param command] and the weapon is as it was then,
## else -1.
func lane_for(tick: int, command: GSWeaponCommand) -> int:
	if lane_tick != tick or command.buttons != _buttons or command.slot != _wanted or _lane_push.call(_table, slot):  # perf-lint: allow dynamic_call one call per player tick; gs-weapon 81 may be absent
		hands_rev += 1
		lane = -1
	return lane


## The weapon [param weapons] just had an idle or cooling tick at [param tick] that left the rig's own bookkeeping settled.
func idled(tick: int) -> void:
	_idle_rev = hands_rev
	_idle_tick = tick


## Whether another idle tick at [param tick] would change nothing on [param weapons] but its spread state: gs-sim
## answered idle, no button is down or was, and the weapon's last tick was such a one with the same row and command.
func rests(tick: int, weapons: AwWeaponRig) -> bool:
	return lane == LANE_IDLE and lane_tick == tick and _idle_rev == hands_rev and _buttons == 0 and _prev == 0 \
			and weapons._last_tick == _idle_tick


## [method rests] for a trigger held inside the cadence: gs-sim answered cooling, the buttons are those of the command
## before, and the weapon's last tick was a joined or lent one with the same row and command.
func cools(tick: int, weapons: AwWeaponRig) -> bool:
	return lane == LANE_COOL and lane_tick == tick and _idle_rev == hands_rev and _prev == _buttons \
			and weapons._last_tick == _idle_tick


## [method spread_lent] for a cooling weapon.
func cooling_lent() -> bool:
	if _cool_lent.call():  # perf-lint: allow dynamic_call one call per cooling player; gs-weapon 83 may be absent
		return true
	_cool_rev = -1
	if resident:
		_table.write_cool(slot, 0)
	return _cool_lend.call(_table, slot)  # perf-lint: allow dynamic_call once per cooling spell; gs-weapon 83 may be absent


## The arsenal's part of a lent cooling tick; false when a reload finishes and the caller runs the whole tick. No call
## while gs-sim counts the tick and nothing else is due ([member _cool_until]): a write to the weapon moves [member hands_rev].
func cooling_tick(tick: int) -> bool:
	if cool_counted(tick):
		clock_skips += 1
		return true
	if _cool_tick.call(tick) == null:  # perf-lint: allow dynamic_call only when a tick is due; gs-weapon 83 may be absent
		return false
	if _cool_clock.is_valid():
		_cool_until = _cool_clock.call(tick)  # perf-lint: allow dynamic_call only when a tick is due; gs-weapon 86 may be absent
		_cool_rev = hands_rev
		if resident:
			_table.write_cool(slot, _cool_until)
	return true


## Whether [method cooling_tick] at [param tick] would only count: gs-sim holds the trigger's count and nothing is due.
func cool_counted(tick: int) -> bool:
	return _cool_rev == hands_rev and tick < _cool_until


## The spread tick of a cooling weapon gs-sim declined at [param tick], its state back in script.
func cooling_declined(tick: int) -> void:
	if _cool_clock.is_valid():
		_arsenal.call(&"cooling_lent_declined", tick)  # perf-lint: allow dynamic_call a declined row only; gs-weapon 86 may be absent
	else:
		_arsenal.cooling_batch_declined()


## Whether the held weapon's spread state is in this row, lent now if it was not.
func spread_lent() -> bool:
	return _lent.call() or _lend.call(_table, slot)  # perf-lint: allow dynamic_call one call per resting player; gs-weapon 82 may be absent


## Takes a lent spread state back into the script's weapon; nothing when none is out.
func recall_spread() -> void:
	if _recall.is_valid():
		_recall.call()  # perf-lint: allow dynamic_call on release or a declined row; gs-weapon 82 may be absent


func _on_damage(_damage: GSDamage) -> void:
	push_vitals()


func _on_healed(_amount: float, _source: int) -> void:
	push_vitals()


func _on_armour(_value: float) -> void:
	push_vitals()
