extends RefCounted
## The bots' contact build in gs-sim ([code]GSSimBotContacts[/code]): every player's record, contact table row and weapon in hand in one
## call a tick. The table and the weapons stay resident between ticks and only changed rows are worked out again.

const CHANNEL := "fc.bots"
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayer := preload("fc_player.gd")

## Ticks whose contacts gs-sim built, whose table it filled and whose weapons in hand it wrote, for the suites.
static var built: int = 0
static var tabled: int = 0
static var armed: int = 0
## Ticks whose table was resident, rows gs-sim kept and rows it worked out, and weapon rows kept from last tick, for the suites.
static var resident_ticks: int = 0
static var resident_kept: int = 0
static var resident_wrote: int = 0
static var arm_rows_kept: int = 0
## Bots whose views gs-sim set up, for the suites.
static var setup_bots: int = 0
## Ticks whose shot speeds were worked out only for the moved rows, and the rows kept, for the suites.
static var proj_ticks: int = 0
static var proj_kept: int = 0
## Ticks whose tier rows gs-sim read, for the suites.
static var tiers_read: int = 0
## The rows [method read_tier_rows] last filled.
static var tier_eyes := PackedVector3Array()
static var tier_looks := PackedVector3Array()
static var tier_ids := PackedInt32Array()
static var tier_at := PackedVector3Array()

var _sim: Object = null
var _tried: bool = false
var _table: GSBotContactTable = null
## The tick the table was filled on and its ids.
var _tabled_tick: int = -1
var _tabled_ids := PackedInt64Array()
## The gather's players as last handed (rebuilt only when the list changes): the world's instance id (the world holds this
## object, so not the world itself), the list, a plain copy for gs-sim, the contacts, the players by id and the ids.
var _g_world: int = 0
var _g_players: Array[FcPlayer] = []
var _g_list: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
var _g_contacts: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
var _g_by_player: Dictionary[int, FcPlayer] = {}
var _g_ids := PackedInt64Array()
## The weapon rows gs-sim's gather found moved since the last [method take_arm_moved], and whether every row must be read again
## instead (the roster changed or gs-sim did not keep the rows); the tick they were gathered on.
var _proj_moved := PackedInt32Array()
var _proj_full: bool = true
var _proj_tick: int = -1
## Whether the last build's weapons in hand were gs-sim's, so what it remembers writing is what the contacts hold.
var _arms_fresh: bool = false
## gs-sim's interned style class index by weapon definition.
var _class_ids: Dictionary[GSWeaponDef, int] = {}
var _arm_classes := PackedInt32Array()
var _arm_rounds := PackedInt64Array()


## gs-sim's contact build, or null (no library).
func sim() -> Object:
	if not _tried:
		_tried = true
		if GSSim.has(&"contacts"):
			_sim = ClassDB.instantiate(&"GSSimBotContacts")
			_sim.call(&"gather_stock", FcPlayer, GSFpsState, GSWeaponArsenal)
		else:
			GSLog.warn(CHANNEL, "bot contacts: this gs-sim has no GSSimBotContacts; bots see nobody")
	return _sim


## Builds [param world]'s contacts for [param players] and hands their columns to its row table. False, with the contacts and players
## cleared, without gs-sim or when it refuses the players.
func build(world: Object, players: Array[FcPlayer], tick: int, eye: float, aim: float, teams: bool) -> bool:
	var contacts: Array = world._contacts  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var by_player: Dictionary[int, FcPlayer] = world._players
	var native := sim()
	if native == null:
		contacts.clear()
		by_player.clear()
		return false
	if world.get_instance_id() != _g_world or players != _g_players:
		_gather_players(world, players)
	contacts.assign(_g_contacts)
	by_player.assign(_g_by_player)
	var keep := _arms_fresh
	var launch := _launch_enabled(world)
	var t_g := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var wrote: int = native.call(&"gather", _g_list, contacts, teams, eye, aim, launch, true, keep)  # perf-lint: allow dynamic_call by name so a gs-sim without gather parses; once a tick
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_gather", t_g)
	if wrote < 0:
		push_error("bot contacts: gs-sim's gather refused these players")
		_arms_fresh = false
		_proj_full = true
		_g_world = 0
		contacts.clear()
		by_player.clear()
		return false
	built += 1
	resident_ticks += 1
	resident_wrote += wrote
	resident_kept += contacts.size() - wrote
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_filled", t_g)
	_arms_fresh = _arm_gathered(world, native, players, contacts, tick)
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_arm", t_g)
	_take_table(world, native, tick, contacts, _g_ids)
	if t_g != 0: t_g = FcFrameProbe.lap(&"bcg_table", t_g)
	_build_rows(world, contacts, _g_ids)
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


## For [param world]'s shot speeds: the gather's players and the rows of them whose weapon moved since the last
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


## The table's columns to [param world]'s row table, shared (copy on write).
func _build_rows(world: Object, contacts: Array, ids: PackedInt64Array) -> void:  # perf-lint: allow untyped_array gs-sim's plain VarArray of contacts, as in build
	var bot_rows: Object = world.get(&"_bot_rows")
	bot_rows.call(&"take_cols", contacts.duplicate(), ids, _table.points, _table.teams, _table.alive,
		_table.eyes, _table.positions)


## Whether [param world]'s bodies may air-jump (its tunables, made once a tick).
static func _launch_enabled(world: Object) -> bool:
	var tunables: GSFpsTunables = world._tunables
	if tunables == null:
		tunables = world._body_tunables()
		world._tunables = tunables
	return tunables != null and tunables.launch_enabled


## The loadouts and weapon rows of the players whose row gs-sim's gather found moved (every player's when nothing was kept), then the
## weapons in hand through its fill_arms. Whether gs-sim wrote them.
func _arm_gathered(world: Object, native: Object, players: Array[FcPlayer], contacts: Array, tick: int) -> bool:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var n := players.size()
	var keep := _arms_fresh and _arm_classes.size() == n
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
			_arm_row(world, native, players[i], contacts[i], i, tick)
		arm_rows_kept += n - moved.size()
	else:
		for i in n:
			_arm_row(world, native, players[i], contacts[i], i, tick)
	return _arm_write(native, contacts)


## Writes [param c]'s loadout and its row [param i] of what fill_arms takes; each style class is interned once per definition.
func _arm_row(world: Object, native: Object, p: FcPlayer, c: GSBotContact, i: int, tick: int) -> void:
	c.loadout = world._loadout_of(p, tick)
	var slot: GSWeaponSlot = p.arsenal.current() if p.arsenal != null else null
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


## gs-sim's fill_arms of [member _arm_classes] and [member _arm_rounds] into [param contacts]. Whether it wrote them.
func _arm_write(native: Object, contacts: Array) -> bool:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	var t_c := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var wrote: bool = native.fill_arms(contacts, _arm_classes, _arm_rounds, _arms_fresh)
	if wrote:
		armed += 1
	else:
		push_error("bot contacts: gs-sim's fill_arms declined these weapons")
	if t_c != 0: FcFrameProbe.lap(&"brc_weapon", t_c)
	return wrote


## Hands gs-sim's filled columns to [param world] as its [GSBotContactTable]. The objects hold only what a read of their row
## wrote, never the whole tick's.
func _take_table(world: Object, native: Object, tick: int, contacts: Array, ids: PackedInt64Array) -> void:  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	if _table == null:
		_table = GSBotContactTable.new()
	_table.take(tick, contacts, ids, native.positions(), native.velocities(), native.floats(),
		native.teams(), native.flags(), native.points(), native.eyes(), native.alive())
	world.set_table(_table)
	_tabled_tick = tick
	_tabled_ids = ids
	tabled += 1


## Whether [method setup_views] can set up [param world]'s bots this tick: the world's table is the one gs-sim
## filled for this tick (its columns are gs-sim's own).
func setup_ready(world: Object) -> bool:
	return _sim != null and _table != null and _tabled_tick == _table.version \
			and world.call(&"table") == _table  # perf-lint: allow dynamic_call World is fc_bots_world's inner class; once a tick


## gs-sim's view setup for the bots at table [param rows] (its row written onto its contact, its recoil-corrected view), [param turn] three per bot (1 or 0, yaw, pitch: the view
## it meant) and [param last] its last think's position (INF: none, or on a ride). Per bot 1 when it moved further than [param jump];
## empty when gs-sim declined (nothing written).
func setup_views(rows: PackedInt32Array, turn: PackedFloat64Array, last: PackedVector3Array, jump: float) -> PackedByteArray:
	var hops: PackedByteArray = _sim.call(&"setup_views", _table, _table.views, rows, turn, last, jump)  # perf-lint: allow dynamic_call by name so a gs-sim without it parses; once a tick
	if hops.size() == rows.size():
		setup_bots += rows.size()
	return hops


## gs-sim's brain setup plan for the bots [param ids] at table [param rows] (see [method FcBots.setup_kept] and
## [method FcBots.setup_objective]): per bot 1 register, 2 sync, 4 assign; empty when it declined.
func setup_plan(ids: PackedInt32Array, rows: PackedInt32Array, flags: PackedByteArray, epoch: int, revision: int,
		objective: bool) -> PackedByteArray:
	return _sim.call(&"setup_plan", ids, rows, flags, epoch, revision, objective)  # perf-lint: allow dynamic_call by name so a gs-sim without it parses; once a tick


## Fills the tiers' rows [member tier_eyes], [member tier_looks], [member tier_ids], [member tier_at] from the table gs-sim filled at
## [param tick]: the live people's eyes and views and the live bots' ids and positions. Cleared when it holds no such table.
func read_tier_rows(brains: Dictionary[int, GSBotBrain], tick: int) -> void:
	if _sim == null or tick != _tabled_tick:
		clear_tier_rows()
		return
	var got: Array = _sim.call(&"world_rows", _tabled_ids, PackedInt64Array(brains.keys()), true, 0.0)  # perf-lint: allow all by name so a gs-sim without it parses; one call a tick hands back packed arrays of different types
	if got.size() != 7:
		push_error("bot contacts: gs-sim's world_rows does not fit this table")
		clear_tier_rows()
		return
	tier_eyes = got[0]
	tier_looks = got[1]
	tier_ids = got[2]
	tier_at = got[3]
	tiers_read += 1


## No tier rows (the tiers do not apply, or there is no table).
static func clear_tier_rows() -> void:
	tier_eyes.clear()
	tier_looks.clear()
	tier_ids.clear()
	tier_at.clear()
