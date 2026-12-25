extends RefCounted
## The bots' contact build in gs-sim ([code]GSSimBotContacts[/code], `bot_native_contacts`): every [GSBotContact] field and sight
## row in one call, bit for bit the script loop (headless_botthreads); [member delta], [member table], [member arms] narrow it.
## [member resident] keeps table and weapons between ticks and rewrites only changed rows (headless_sb_begin_parity).

const CHANNEL := "fc.bots"
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayer := preload("fc_player.gd")

## Head flags of a record (gs-sim-contacts' CONTROLLER, ALIVE and HEALTH).
const CONTROLLER := 1
const ALIVE := 2
const HEALTH := 4
## Head floats before the state columns.
const HEAD := 6

## Whether the bots' worlds build contacts in gs-sim (cvar `bot_native_contacts`).
static var enabled: bool = true
## Whether gs-sim writes only the kept fields that changed (cvar `bot_native_contacts_delta`; needs a gs-sim with fill_changed).
static var delta: bool = true
## Ticks whose contacts gs-sim built, for the suites.
static var built: int = 0
## Whether gs-sim fills the contact table instead of the objects (cvar `bot_contact_table`; needs fill_table).
static var table: bool = true
## Ticks whose contacts gs-sim filled as a table, for the suites.
static var tabled: int = 0
## Whether gs-sim writes the weapon in hand (cvar `bot_native_contact_arms`; needs fill_arms).
static var arms: bool = true
## Ticks whose weapons in hand gs-sim wrote, for the suites.
static var armed: int = 0
## Whether the table and the weapons in hand stay resident from tick to tick (cvar `bot_native_resident`; needs fill_resident, and
## [member table]): only changed rows are worked out again. Off: every row is packed into a fresh table every tick.
static var resident: bool = true
## Ticks whose table was resident, rows gs-sim kept and rows it worked out, and weapon rows kept from last tick, for the suites.
static var resident_ticks: int = 0
static var resident_kept: int = 0
static var resident_wrote: int = 0
static var arm_rows_kept: int = 0
## Resident ticks whose rows gs-sim read from the heads and state columns (fill_resident_parts), for the suites.
static var parts_ticks: int = 0
## Whether the bots' own views are set up in gs-sim in one call a tick ([method setup_views], cvar `bot_native_setup`; needs setup_views and
## a table gs-sim filled this tick): each bot's row written onto its contact, its recoil-corrected view and the teleport test, to the bit
## [method FcBots.think_setup]'s (`headless_sb_begin_parity`). Off: each bot is set up in script in turn.
static var setup: bool = true
## Bots whose views gs-sim set up, for the suites.
static var setup_bots: int = 0
## Whether every player's record and the weapon rows that moved are read in gs-sim in one call a tick ([method build], cvar
## `bot_native_gather`; needs a resident parts build with the arms, and GSSimBotContacts.gather): the same table and weapons to the bit as
## the script loop's (`headless_sb_begin_parity`). Off: the script loop reads them.
static var gather: bool = true
## Ticks gs-sim gathered, for the suites.
static var gathered: int = 0
## Whether the bots' worlds work out each player's shot speed again only for the weapon rows gs-sim's gather found moved
## ([method take_arm_moved], cvar `bot_native_proj`): the same speeds as reading every player's gun each tick (`headless_sb_begin_parity`,
## counted in [member mismatches] under [member verify]). Off, or on a tick the script loop built: every player is read.
static var proj_moved: bool = true
## Ticks whose shot speeds were worked out only for the moved rows, and the rows kept, for the suites.
static var proj_ticks: int = 0
static var proj_kept: int = 0
## The suite's check: every resident tick also fills a fresh table and arms every row from the script, and counts what differs.
static var verify: bool = false
static var verified: int = 0
static var mismatches: int = 0
## The bots' main-thread refresh in gs-sim (cvar `bot_native_refresh`): off, the script builds the contacts whatever
## [member enabled] says, and the brains hear in script ([code]GSBotBrain.native_hear[/code]). See [method set_native_refresh].
static var native_refresh: bool = true
## Whether a missing native half of the refresh was reported (once a process).
static var _refresh_warned: bool = false
## Whether gs-sim reads the think tiers' rows off the table it holds (cvar `bot_native_tier_rows`; needs world_rows).
static var native_tiers: bool = true
## Ticks whose tier rows gs-sim read, for the suites.
static var tiers_read: int = 0
## The rows [method tier_rows] last filled, reused tick to tick.
static var tier_eyes := PackedVector3Array()
static var tier_looks := PackedVector3Array()
static var tier_ids := PackedInt32Array()
static var tier_at := PackedVector3Array()

var _sim: Object = null
var _tried: bool = false
## Whether gs-sim has fill_changed.
var _has_delta: bool = false
## Whether gs-sim has fill_table.
var _has_table: bool = false
var _table: GSBotContactTable = null
## Whether gs-sim has fill_arms.
var _has_arms: bool = false
## Whether gs-sim has fill_resident.
var _has_resident: bool = false
## Whether gs-sim has setup_views.
var _has_setup: bool = false
## Whether that setup_views writes a turned view into the table's row too.
var _has_turns: bool = false
var _has_plan: bool = false
var _has_gather: bool = false
## Whether gs-sim has world_rows.
var _has_world_rows: bool = false
## Whether the weapon rows were last kept by gs-sim's gather (its keys, not [member _arm_contacts]).
var _arm_native: bool = false
## The gather's players as last handed (rebuilt only when the list changes): the world's instance id (the world holds this
## object, so not the world itself), the list, a plain copy for gs-sim, the contacts, the players by id and the ids.
var _g_world: int = 0
var _g_players: Array[FcPlayer] = []
var _g_list: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
var _g_contacts: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
var _g_by_player: Dictionary[int, FcPlayer] = {}
var _g_ids := PackedInt64Array()
## The weapon rows gs-sim's gather found moved since the last [method take_arm_moved], and whether every row must be read again
## instead (the roster changed, gs-sim did not keep the rows, or the script loop built); the tick they were gathered on.
var _proj_moved := PackedInt32Array()
var _proj_full: bool = true
var _proj_tick: int = -1
## Whether a player of the last [method _gather_check] had a controller.
var _g_controlled: bool = false
## The tick [member _table] was last taken from gs-sim's columns.
var _tabled_tick: int = -1
## That table's player ids, one a row.
var _tabled_ids := PackedInt64Array()
## Whether gs-sim has fill_resident_parts.
var _has_parts: bool = false
## The resident build's heads, [constant HEAD] per player, written in place tick to tick.
var _heads := PackedFloat64Array()
## The resident build's state columns per player: each state's own array (no copy), dropped again after the fill.
var _states: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray of packed columns
## [member verify]'s fresh table.
var _twin: Object = null
## Per weapon row, what it was worked out from last tick: the contact, the arsenal, its revision and the slot in hand.
var _arm_contacts: Array[GSBotContact] = []
var _arm_arsenals: Array[Object] = []
var _arm_revs := PackedInt64Array()
var _arm_slots: Array[GSWeaponSlot] = []
## Whether the arsenals have revision() (gs-weapon API 51), looked up on the first arsenal; -1 until then.
var _arm_by_rev: int = -1
## Whether the last build's weapons in hand were gs-sim's, so what it remembers writing is what the contacts hold.
var _arms_fresh: bool = false
## gs-sim's interned style class index by weapon definition.
var _class_ids: Dictionary[GSWeaponDef, int] = {}
var _arm_classes := PackedInt32Array()
var _arm_rounds := PackedInt64Array()
## Whether the last build was gs-sim's, so what it remembers writing is what the contacts hold.
var _fresh: bool = false
var _head := PackedFloat64Array()
## The state columns of a player without a controller: its position, then zeros.
var _bare := PackedFloat64Array()


## `bot_native_refresh`: [param on] builds the contacts (with [member enabled]) and hears in gs-sim, off both in script; the same
## contacts, sounds and match to the bit (`headless_botthreads` plays seeded 31-bot matches both ways). A library without one of
## them warns once and that half stays in script.
static func set_native_refresh(on: bool) -> void:
	native_refresh = on
	GSBotBrain.native_hear = on
	if on and not _refresh_warned and not refresh_available():
		_refresh_warned = true
		GSLog.warn(CHANNEL, "bot_native_refresh: this gs-sim has no GSSimBotContacts or GSSimBotMind.hear; that half of the bots' refresh runs in script")


## Whether gs-sim has both halves of the refresh (the contact build and the hearing).
static func refresh_available() -> bool:
	return GSSim.has(&"contacts") and ClassDB.class_exists(GSBotAim.MIND_CLASS) and ClassDB.class_has_method(GSBotAim.MIND_CLASS, &"hear")


## gs-sim's contact build, or null (off, or no library).
func sim() -> Object:
	if not enabled or not native_refresh:
		return null
	if not _tried:
		_tried = true
		if not GSSim.has(&"contacts") and not _refresh_warned:
			_refresh_warned = true
			GSLog.warn(CHANNEL, "bot contacts: this gs-sim has no GSSimBotContacts; the script builds the bots' contacts")
		if GSSim.has(&"contacts"):
			_create_sim()
	return _sim


## Makes gs-sim's contact build once and notes which of its fills this library has.
func _create_sim() -> void:
	_sim = ClassDB.instantiate(&"GSSimBotContacts")
	_has_delta = _sim.has_method(&"fill_changed")
	_has_table = _sim.has_method(&"fill_table")
	_has_arms = _sim.has_method(&"fill_arms")
	_has_resident = _sim.has_method(&"fill_resident")
	_has_parts = _sim.has_method(&"fill_resident_parts")
	_has_setup = _sim.has_method(&"setup_views")
	_has_turns = _sim.has_method(&"turns_rows")
	_has_plan = _sim.has_method(&"setup_plan")
	_has_gather = _sim.has_method(&"gather")
	if _sim.has_method(&"gather_stock"):
		_sim.call(&"gather_stock", FcPlayer, GSFpsState, GSWeaponArsenal)
	_has_world_rows = _sim.has_method(&"world_rows")
	_head.resize(HEAD)
	_bare.resize(int(_sim.stride()) - HEAD)


## Builds [param world]'s contacts for [param players] in gs-sim, as [method FcBots.World.refresh]'s loop does, and hands the sight
## rows to its row table when [param rows]. False, with the contacts and players cleared again, when gs-sim is off or the records do
## not fit it (a state of another stride): the caller's script loop builds them.
func build(world: Object, players: Array[FcPlayer], tick: int, eye: float, aim: float, teams: bool, rows: bool) -> bool:
	var native := sim()
	if native == null:
		return _no_sim()
	var contacts: Array = world._contacts  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var by_id: Dictionary[int, GSBotContact] = world._by_id
	var by_player: Dictionary[int, FcPlayer] = world._players
	var tabling := table and _has_table
	var parts := tabling and resident and _has_resident and _has_parts
	var records := PackedFloat64Array()
	var ids := PackedInt64Array()
	var head := _head
	var controlled := false
	var arming := arms and _has_arms and bool(world.get(&"_styled"))
	if parts and arming and gather and _has_gather and _build_gathered(world, native, players, tick, eye, aim, teams, rows):
		return true
	_proj_full = true
	var row := 0
	if parts:
		_heads.resize(players.size() * HEAD)
		_states.resize(players.size())
	for p: FcPlayer in players:
		var c: GSBotContact = by_id.get(p.player_id)
		if c == null:
			c = GSBotContact.new()
			c.id = p.player_id
			by_id[c.id] = c
		contacts.append(c)
		by_player[c.id] = p
		ids.append(c.id)
		var health := p.health
		var controller := p.controller
		head[0] = (CONTROLLER if controller != null else 0) | (ALIVE if p.is_alive() else 0) | (HEALTH if health != null else 0)
		head[1] = p.team if teams else 0
		if health != null:
			head[3] = health.health
			head[4] = health.max_health
		if controller != null:
			var state := controller.state
			head[2] = state.pitch
			if parts:
				_states[row] = state.columns()
			else:
				records.append_array(head)
				records.append_array(state.columns())
			controlled = true
		else:
			var at := p.global_position
			_bare[0] = at.x
			_bare[1] = at.y
			_bare[2] = at.z
			if parts:
				_states[row] = _bare.duplicate()  # perf-lint: allow alloc only a player without a controller (none in a bot match)
			else:
				records.append_array(head)
				records.append_array(_bare)
		if parts:
			_build_head(row)
		row += 1
		if not arming:
			_build_dress(world, c, p, tick)
	var launch := controlled and _launch_enabled(world)
	if parts:
		records = _joined() if verify else records
	var changed_only := delta and _has_delta and not tabling
	if changed_only and not _fresh:
		native.call(&"forget")
	_fresh = false
	if not _fill(native, contacts, records, eye, aim, launch, tabling, changed_only):
		return _build_give_up(contacts, by_player)
	built += 1
	_arms_fresh = arming and _arm(world, native, players, contacts, tick)
	if tabling:
		_take_table(world, native, tick, contacts, ids)
	else:
		_fresh = true
	if rows:
		_build_rows(world, native, contacts, ids, tabling)
	return true


## [method build] in one gs-sim call: the records and the weapon rows that moved read by GSSimBotContacts.gather, then the arms, table
## and rows as the script loop's. False, with nothing left behind, when gs-sim refused them (the script loop then builds this tick).
func _build_gathered(world: Object, native: Object, players: Array[FcPlayer], tick: int, eye: float, aim: float, teams: bool, rows: bool) -> bool:
	var contacts: Array = world._contacts  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var by_player: Dictionary[int, FcPlayer] = world._players
	if world.get_instance_id() != _g_world or players != _g_players:
		_gather_players(world, players)
	contacts.assign(_g_contacts)
	by_player.assign(_g_by_player)
	var keep := resident and _arms_fresh and _arm_native
	var launch := _launch_enabled(world)
	var t_g := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var wrote: int = native.call(&"gather", _g_list, contacts, teams, eye, aim, launch, true, keep)  # perf-lint: allow dynamic_call by name so a gs-sim without gather parses; once a tick
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_gather", t_g)
	if wrote < 0:
		push_error("bot contacts: gs-sim's gather refused these players; the script loop gathers them from now on")
		_has_gather = false
		_arm_native = false
		_g_world = 0
		contacts.clear()
		by_player.clear()
		return false
	parts_ticks += 1
	gathered += 1
	var records := PackedFloat64Array()
	if verify:
		records = _gather_check(native, players, teams)
	_resident_filled(native, wrote, records, eye, aim, launch and _g_controlled, contacts.size())
	_fresh = false
	built += 1
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_filled", t_g)
	_arms_fresh = _arm_gathered(world, native, players, contacts, tick)
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_arm", t_g)
	_take_table(world, native, tick, contacts, _g_ids)
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_table", t_g)
	if rows:
		_build_rows(world, native, contacts, _g_ids, true)
	if t_g != 0: FcFrameProbe.lap(&"bcg_rows", t_g)
	return true


## The gather's players for [param players] (see [member _g_players]), each with its contact (last tick's object, or a new one).
func _gather_players(world: Object, players: Array[FcPlayer]) -> void:
	var by_id: Dictionary[int, GSBotContact] = world._by_id
	_g_world = world.get_instance_id()
	_proj_full = true
	_g_players.assign(players)
	_g_list.assign(players)
	_g_contacts.clear()
	_g_by_player.clear()
	# A new array, not cleared in place: the world's table holds the last one by reference and rebuilds its id index only when
	# the ids it is handed are not that same array.
	_g_ids = PackedInt64Array()  # perf-lint: allow alloc only when the roster changes
	for p: FcPlayer in players:
		var c: GSBotContact = by_id.get(p.player_id)
		if c == null:
			c = GSBotContact.new()
			c.id = p.player_id
			by_id[c.id] = c
		_g_contacts.append(c)
		_g_by_player[c.id] = p
		_g_ids.append(c.id)


## For [param world]'s shot speeds ([member proj_moved]): the gather's players and the rows of them whose weapon moved since the last
## call, gathered on [param tick]; null when every player must be read again (not gathered this tick, another world or roster, or a
## row not kept). Either way the next call starts from here.
func take_arm_moved(world: Object, tick: int) -> Variant:
	var full := _proj_full or _proj_tick != tick or world.get_instance_id() != _g_world
	_proj_full = false
	if full:
		_proj_moved.clear()
		return null
	var out := [_g_list, _proj_moved.duplicate()]  # perf-lint: allow alloc once a tick, a handful of rows
	_proj_moved.clear()
	return out


## [method build] without gs-sim: nothing is fresh and the shot speeds read every player again. Always false.
func _no_sim() -> bool:
	_proj_full = true
	_fresh = false
	_arms_fresh = false
	return false


## [member verify] on a gathered build: the records the script loop packs for [param players], against gs-sim's (each differing tick counts
## once in [member mismatches]). The script's records, for the table check.
func _gather_check(native: Object, players: Array[FcPlayer], teams: bool) -> PackedFloat64Array:
	var records := PackedFloat64Array()  # perf-lint: allow alloc the suite's check only
	var head := _head
	_g_controlled = false
	for p: FcPlayer in players:
		var health := p.health
		var controller := p.controller
		head[0] = (CONTROLLER if controller != null else 0) | (ALIVE if p.is_alive() else 0) | (HEALTH if health != null else 0)
		head[1] = p.team if teams else 0
		if health != null:
			head[3] = health.health
			head[4] = health.max_health
		if controller != null:
			var state := controller.state
			head[2] = state.pitch
			records.append_array(head)
			records.append_array(state.columns())
			_g_controlled = true
		else:
			var at := p.global_position
			_bare[0] = at.x
			_bare[1] = at.y
			_bare[2] = at.z
			records.append_array(head)
			records.append_array(_bare)
	verified += 1
	var theirs: PackedFloat64Array = native.call(&"gather_records")  # perf-lint: allow dynamic_call the suite's check only
	if var_to_bytes(theirs) != var_to_bytes(records):
		mismatches += 1
	return records


## [member _head] copied into the roster's head rows at [param row].
func _build_head(row: int) -> void:
	var at_head := row * HEAD
	for k in HEAD:
		_heads[at_head + k] = _head[k]


## [param c]'s loadout and weapon from [param p], as the script loop gives them when the arms are not built in gs-sim.
func _build_dress(world: Object, c: GSBotContact, p: FcPlayer, tick: int) -> void:
	var t_c := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	c.loadout = world._loadout_of(p, tick)
	if t_c != 0: t_c = FcFrameProbe.lap(&"brc_loadout", t_c)
	world._weapon_of(c, p)
	if t_c != 0: FcFrameProbe.lap(&"brc_weapon", t_c)


## [method build] when gs-sim refused the records: off for good, the half-built contacts cleared, so the script loop builds them. Always false.
func _build_give_up(contacts: Array, by_player: Dictionary[int, FcPlayer]) -> bool:  # perf-lint: allow untyped_array gs-sim's plain VarArray of contacts, as in build
	push_error("bot contacts: gs-sim's contact build does not fit these players' state; the script builds them from now on")
	_sim = null
	_arms_fresh = false
	contacts.clear()
	by_player.clear()
	return false


## The sight rows handed to [param world]'s row table: the table's columns when [param tabling], else read from [param native].
func _build_rows(world: Object, native: Object, contacts: Array, ids: PackedInt64Array, tabling: bool) -> void:  # perf-lint: allow untyped_array gs-sim's plain VarArray of contacts, as in build
	var bot_rows: Object = world.get(&"_bot_rows")
	if tabling:
		# The table's columns, shared (copy on write): each gs-sim getter copies a whole column, so ask once for both.
		bot_rows.call(&"take_cols", contacts.duplicate(), ids, _table.points, _table.teams, _table.alive,
			_table.eyes, _table.positions)
	else:
		bot_rows.call(&"take", contacts.duplicate(), ids, native)


## Whether [param world]'s bodies may air-jump (its tunables, made once a tick).
static func _launch_enabled(world: Object) -> bool:
	var tunables: GSFpsTunables = world._tunables
	if tunables == null:
		tunables = world._body_tunables()
		world._tunables = tunables
	return tunables != null and tunables.launch_enabled


## The loadouts, then the weapons in hand of [param contacts] through gs-sim's fill_arms (each style class interned once per definition);
## a gs-sim that declines them leaves it to the world's [code]_weapon_of[/code] from now on. Whether gs-sim wrote them.
func _arm(world: Object, native: Object, players: Array[FcPlayer], contacts: Array, tick: int) -> bool:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var t_c := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var n := players.size()
	var keep := resident and _arms_fresh and not _arm_native and _arm_contacts.size() == n
	_arm_native = false
	arm_rows_kept += _arm_rows(world, native, players, contacts, tick, keep)
	if keep and verify:
		_verify_arms(world, native, players, contacts, tick)
	if t_c != 0: FcFrameProbe.lap(&"brc_loadout", t_c)
	return _arm_write(world, native, players, contacts)


## [method _arm] after gs-sim's gather: only the rows whose contact, arsenal, revision or slot in hand moved
## (GSSimBotContacts.gather_arm_rows) are read again, the rest keep what they hold. Whether gs-sim wrote them.
func _arm_gathered(world: Object, native: Object, players: Array[FcPlayer], contacts: Array, tick: int) -> bool:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var n := players.size()
	var keep := resident and _arms_fresh and _arm_native and _arm_classes.size() == n
	_arm_classes.resize(n)
	_arm_rounds.resize(n * 2)
	var moved: PackedInt32Array = native.call(&"gather_arm_rows")  # perf-lint: allow dynamic_call by name so a gs-sim without gather parses; once a tick
	# Kept only up to a row a player: a world that never takes them (no brains in par) reads every row on its next take.
	if keep and _proj_moved.size() + moved.size() <= n:
		_proj_moved.append_array(moved)
	else:
		_proj_full = true
		_proj_moved.clear()
	_proj_tick = tick
	if keep:
		for i: int in moved:
			_arm_gather_row(world, native, players[i], contacts[i], i, tick)
		arm_rows_kept += n - moved.size()
		if verify:
			_verify_arms(world, native, players, contacts, tick)
	else:
		for i in n:
			_arm_gather_row(world, native, players[i], contacts[i], i, tick)
	_arm_native = true
	_arm_contacts.clear()
	return _arm_write(world, native, players, contacts)


## [method _arm_row] for a row gs-sim's gather found moved.
func _arm_gather_row(world: Object, native: Object, p: FcPlayer, c: GSBotContact, i: int, tick: int) -> void:
	var slot: GSWeaponSlot = p.arsenal.current() if p.arsenal != null else null
	_arm_row(world, native, p, c, slot, i, tick)


## gs-sim's fill_arms of [member _arm_classes] and [member _arm_rounds] into [param contacts]; when it declines, the world's
## [code]_weapon_of[/code] writes them, from now on. Whether gs-sim wrote them.
func _arm_write(world: Object, native: Object, players: Array[FcPlayer], contacts: Array) -> bool:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var t_c := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var wrote: bool = native.fill_arms(contacts, _arm_classes, _arm_rounds, delta and _arms_fresh)
	if wrote:
		armed += 1
	else:
		push_error("bot contacts: gs-sim's fill_arms declined these weapons; the script writes them from now on")
		_has_arms = false
		_arm_native = false
		for i in players.size():
			world._weapon_of(contacts[i], players[i])
	if t_c != 0: FcFrameProbe.lap(&"brc_weapon", t_c)
	if not wrote:
		_arm_contacts.clear()
	return wrote


## Writes [param contacts]' loadouts and the rows fill_arms takes ([member _arm_classes], [member _arm_rounds]); with [param keep], a row
## whose contact, arsenal, revision and slot in hand are last call's keeps what it holds (the revision moves with every weapon, magazine and
## refit, so the loadout and rounds are the same). The rows kept.
func _arm_rows(world: Object, native: Object, players: Array[FcPlayer], contacts: Array, tick: int, keep: bool) -> int:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var n := players.size()
	_arm_classes.resize(n)
	_arm_rounds.resize(n * 2)
	_arm_contacts.resize(n)
	_arm_arsenals.resize(n)
	_arm_revs.resize(n)
	_arm_slots.resize(n)
	var kept := 0
	for i in n:
		var p: FcPlayer = players[i]
		var c: GSBotContact = contacts[i]
		var arsenal: Object = p.arsenal
		var slot: GSWeaponSlot = p.arsenal.current() if arsenal != null else null
		var rev := -1
		if arsenal != null:
			if _arm_by_rev < 0:
				_arm_by_rev = 1 if arsenal.has_method(&"revision") else 0  # perf-lint: allow dynamic_call once per process
			if _arm_by_rev == 1:
				rev = arsenal.call(&"revision")  # perf-lint: allow dynamic_call by name so gs-weapon below API 51 parses; one call replaces the loadout and slot reads
		if keep and rev >= 0 and _arm_contacts[i] == c and _arm_arsenals[i] == arsenal and _arm_revs[i] == rev and _arm_slots[i] == slot:
			kept += 1
			continue
		_arm_contacts[i] = c
		_arm_arsenals[i] = arsenal
		_arm_revs[i] = rev
		_arm_slots[i] = slot
		_arm_row(world, native, p, c, slot, i, tick)
	return kept


## Row [param i]: [param c]'s loadout from [param p], and the class and rounds of [param slot], the weapon in its hand.
func _arm_row(world: Object, native: Object, p: FcPlayer, c: GSBotContact, slot: GSWeaponSlot, i: int, tick: int) -> void:
	c.loadout = world._loadout_of(p, tick)
	if slot == null or slot.def == null:
		_arm_classes[i] = -1
		_arm_rounds[i * 2] = 0
		_arm_rounds[i * 2 + 1] = 0
		return
	var def := slot.def
	var k: int = _class_ids.get(def, -1)
	if k < 0:
		k = native.intern_class(world._class_of(def))
		_class_ids[def] = k
	_arm_classes[i] = k
	_arm_rounds[i * 2] = slot.magazine
	_arm_rounds[i * 2 + 1] = def.magazine


## gs-sim's build of [param records]: the resident table, a fresh table, or [param contacts] written (changed ones only with
## [param changed_only]). False when the records do not fit.
func _fill(native: Object, contacts: Array, records: PackedFloat64Array, eye: float, aim: float, launch: bool, tabling: bool, changed_only: bool) -> bool:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	if tabling and resident and _has_resident:
		if _has_parts:
			var wrote_parts: int = native.call(&"fill_resident_parts", _heads, _states, eye, aim, launch)  # perf-lint: allow dynamic_call by name so a gs-sim without it parses; once a tick
			# Drop the states' columns now: held here, the motor's next write to each would copy it.
			_states.fill(null)
			if wrote_parts >= 0:
				parts_ticks += 1
			return _resident_filled(native, wrote_parts, records, eye, aim, launch, contacts.size())
		return _fill_resident(native, records, eye, aim, launch, contacts.size())
	if tabling:
		return native.call(&"fill_table", records, eye, aim, launch)  # perf-lint: allow dynamic_call by name so a gs-sim without them parses; once a tick
	return native.call(&"fill_changed" if changed_only else &"fill", contacts, records, eye, aim, launch)  # perf-lint: allow dynamic_call by name so a gs-sim without them parses; once a tick


## The resident table brought to [param records] (only changed rows worked out again); false when they do not fit.
func _fill_resident(native: Object, records: PackedFloat64Array, eye: float, aim: float, launch: bool, rows: int) -> bool:
	var wrote: int = native.call(&"fill_resident", records, eye, aim, launch)  # perf-lint: allow dynamic_call by name so a gs-sim without fill_resident parses; once a tick
	return _resident_filled(native, wrote, records, eye, aim, launch, rows)


## Counts a resident fill that worked out [param wrote] rows of [param rows] (false when it failed), and checks it with [member verify]
## ([param records] are then the joined records).
func _resident_filled(native: Object, wrote: int, records: PackedFloat64Array, eye: float, aim: float, launch: bool, rows: int) -> bool:
	if wrote < 0:
		return false
	resident_ticks += 1
	resident_wrote += wrote
	resident_kept += rows - wrote
	if verify:
		_verify_table(native, records, eye, aim, launch)
	return true


## [member verify] on a parts build: the records [member _heads] and [member _states] join to, as the script loop packs them.
func _joined() -> PackedFloat64Array:
	var records := PackedFloat64Array()  # perf-lint: allow alloc the suite's check only
	for i in _states.size():
		records.append_array(_heads.slice(i * HEAD, (i + 1) * HEAD))
		records.append_array(_states[i])
	return records


## [member verify]: a fresh table of the same records, every column compared to the bit with the resident one.
func _verify_table(native: Object, records: PackedFloat64Array, eye: float, aim: float, launch: bool) -> void:
	if _twin == null:
		_twin = ClassDB.instantiate(&"GSSimBotContacts")
	_twin.call(&"fill_table", records, eye, aim, launch)  # perf-lint: allow dynamic_call the suite's check only
	verified += 1
	for column: StringName in [&"positions", &"velocities", &"points", &"eyes", &"teams", &"flags", &"floats", &"alive"]:
		var mine: Variant = native.call(column)  # perf-lint: allow dynamic_call the suite's check only
		var theirs: Variant = _twin.call(column)  # perf-lint: allow dynamic_call the suite's check only
		if var_to_bytes(mine) != var_to_bytes(theirs):
			mismatches += 1


## [member verify]: what the kept weapon rows hold against every row read again from the script.
func _verify_arms(world: Object, native: Object, players: Array[FcPlayer], contacts: Array, tick: int) -> void:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var classes := _arm_classes.duplicate()  # perf-lint: allow alloc the suite's check only
	var rounds := _arm_rounds.duplicate()  # perf-lint: allow alloc the suite's check only
	var loadouts: Array[Dictionary] = []  # perf-lint: allow alloc the suite's check only
	for c: GSBotContact in contacts:
		loadouts.append(c.loadout)
	_arm_rows(world, native, players, contacts, tick, false)
	verified += 1
	for i in contacts.size():
		if (contacts[i] as GSBotContact).loadout != loadouts[i]:
			mismatches += 1
	if classes != _arm_classes or rounds != _arm_rounds:
		mismatches += 1


## Hands gs-sim's filled columns to [param world] as its [GSBotContactTable]. The objects hold only what a read of their row
## wrote, so the next delta build writes every field again (_fresh stays false).
func _take_table(world: Object, native: Object, tick: int, contacts: Array, ids: PackedInt64Array) -> void:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	if _table == null:
		_table = GSBotContactTable.new()
	_table.take(tick, contacts, ids, native.positions(), native.velocities(), native.floats(),
		native.teams(), native.flags(), native.points(), native.eyes(), native.alive())
	world.set_table(_table)
	_tabled_tick = tick
	_tabled_ids = ids
	tabled += 1


## Whether [method setup_views] can set up [param world]'s bots this tick: [member setup] on, and the world's table is the one gs-sim
## filled for this tick (its columns are gs-sim's own).
func setup_ready(world: Object) -> bool:
	return setup and _sim != null and _has_setup and _table != null and _tabled_tick == _table.version \
			and world.call(&"table") == _table  # perf-lint: allow dynamic_call World is fc_bots_world's inner class; once a tick


## gs-sim's view setup for the bots at table [param rows] (see [member setup]), [param turn] three per bot (1 or 0, yaw, pitch: the view
## it meant) and [param last] its last think's position (INF: none, or on a ride). Per bot 1 when it moved further than [param jump];
## empty when gs-sim declined (nothing written; the caller sets them up in script).
func setup_views(rows: PackedInt32Array, turn: PackedFloat64Array, last: PackedVector3Array, jump: float) -> PackedByteArray:
	var hops: PackedByteArray = _sim.call(&"setup_views", _table, _table.views, rows, turn, last, jump)  # perf-lint: allow dynamic_call by name so a gs-sim without it parses; once a tick
	if hops.size() == rows.size():
		setup_bots += rows.size()
		if _has_turns:
			return hops
		for k in rows.size():
			if turn[k * 3] != 0.0:
				turn_row(_table, rows[k], turn[k * 3 + 1], turn[k * 3 + 2])
	return hops


## Writes a bot's turned view into its row of [param t] too: a kept think row (GSBotThinkAll.run_rows) reads the columns, not the
## contact, and would steer from the body's view with the recoil correction still in it.
# hot-script: the fallback of gs-sim's setup_views, for a library without turns_rows and for FcBots.setup_view
static func turn_row(t: GSBotContactTable, row: int, yaw: float, pitch: float) -> void:
	t.floats[row * GSBotContactTable.FLOATS + 2] = yaw
	t.floats[row * GSBotContactTable.FLOATS + 3] = pitch


## gs-sim's brain setup plan for the bots [param ids] at table [param rows] (see [method FcBots.setup_kept] and
## [method FcBots.setup_objective]): per bot 1 register, 2 sync, 4 assign; empty without it or when it declined.
func setup_plan(ids: PackedInt32Array, rows: PackedInt32Array, flags: PackedByteArray, epoch: int, revision: int,
		objective: bool) -> PackedByteArray:
	if not _has_plan:
		return PackedByteArray()
	return _sim.call(&"setup_plan", ids, rows, flags, epoch, revision, objective)  # perf-lint: allow dynamic_call by name so a gs-sim without it parses; once a tick


## [method tier_rows] of the table gs-sim filled at [param tick], read by gs-sim in one call. False when it did not (off, no
## world_rows, or another tick's table): the script reads them.
func read_tier_rows(brains: Dictionary[int, GSBotBrain], tick: int) -> bool:
	if not native_tiers or not _has_world_rows or _sim == null or tick != _tabled_tick:
		return false
	var got: Array = _sim.call(&"world_rows", _tabled_ids, PackedInt64Array(brains.keys()), true, 0.0)  # perf-lint: allow all by name so a gs-sim without it parses; one call a tick hands back packed arrays of different types
	if got.size() != 7:
		push_error("bot contacts: gs-sim's world_rows does not fit this table; the script reads the tier rows from now on")
		_has_world_rows = false
		return false
	tier_eyes = got[0]
	tier_looks = got[1]
	tier_ids = got[2]
	tier_at = got[3]
	tiers_read += 1
	return true


## Fills the tiers' rows [member tier_eyes], [member tier_looks], [member tier_ids], [member tier_at]: the live people's eyes and views
## and the live bots' ids and positions, from [param t] when there is a table, else from [param all]; empty when not [param applies].
static func tier_rows(t: GSBotContactTable, all: Array, brains: Dictionary[int, GSBotBrain], applies: bool) -> void:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var eyes := tier_eyes
	var looks := tier_looks
	var ids := tier_ids
	var at := tier_at
	eyes.clear()
	looks.clear()
	ids.clear()
	at.clear()
	if applies and t != null:
		for i in t.size():
			if t.flags[i] & GSBotContactTable.ALIVE == 0:
				continue
			if brains.has(int(t.ids[i])):
				ids.append(t.ids[i])
				at.append(t.positions[i])
			else:
				eyes.append(t.eyes[i])
				looks.append(GSBotIntent.direction(t.floats[i * GSBotContactTable.FLOATS + 2], t.floats[i * GSBotContactTable.FLOATS + 3]))
	elif applies:
		for c: GSBotContact in all:
			if brains.has(c.id):
				if c.alive:
					ids.append(c.id)
					at.append(c.position)
			elif c.alive:
				eyes.append(c.eye())
				looks.append(GSBotIntent.direction(c.view_yaw, c.view_pitch))
	tier_eyes = eyes
	tier_looks = looks
	tier_ids = ids
	tier_at = at
