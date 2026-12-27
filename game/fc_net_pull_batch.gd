extends RefCounted
## Every player's movement and weapon pull in one gs-sim call a tick ([code]GSSimFpsNetPullBatch.pull[/code], with
## [code]sv_net_pull_apply_native[/code] also writing the nets), to the bit the per-player pulls ([code]headless_netpull_batch_parity[/code]). With [code]sv_net_pull_resident[/code] gs-sim keeps each player's weapon row and last written fields ([code]fc_net_pull_row.gd[/code]).
## A player it leaves out pulls alone in [code]_net_simulate[/code]; the nets are Objects so the scripts make no compile cycle.

const CHANNEL := "fc.net_pull"
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcNetPullNative := preload("fc_net_pull_native.gd")
const FcNetPullRoster := preload("fc_net_pull_roster.gd")
const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")
const FcWalkViews := preload("fc_walk_views.gd")
const Row := preload("fc_net_pull_row.gd")
const Roles := preload("fc_weapon_roles.gd")

## cvar [code]sv_net_pull_batch[/code] (default on): one gs-sim call for every player a tick, where the per-player
## native pulls are on too; off, each player pulls alone.
static var enabled := true
## cvar [code]sv_net_pull_apply_native[/code] (default on): gs-sim writes the batch's net_* fields itself.
static var apply_native := true
## Whether the library has [code]pull_apply[/code] with this game's apply row (checked in [method native]).
static var _can_apply := false
static var _apply_warned := false
## cvar [code]sv_net_pull_resident[/code] (default on): gs-sim keeps the rows between ticks and writes what changed.
static var resident := true
## Whether the library has [code]pull_resident[/code] with this game's rows (checked in [method native]).
static var _can_reside := false
static var _reside_warned := false
## cvar [code]sv_net_pull_rest_native[/code] (default on): gs-sim also writes the kept players' vitals, flags and points
## and their identities' relevance and aim, where the script's [code]_pull_rest[/code] did.
static var rest_native := true
## Whether the library has [code]write_rest[/code] with this game's row (checked in [method native]).
static var _can_rest := false
static var _rest_warned := false
## cvar [code]sv_net_pull_states_native[/code] (default on): gs-sim reads a kept player's movement from his resident motor
## row, so the pull hands over his view alone.
static var states_native := true
## Whether the library has [code]pull_states[/code] (checked in [method native]).
static var _can_state := false
static var _state_warned := false
## Movement pulls gs-sim read for itself, for the parity suite and a match's report.
static var state_pulls: int = 0
## The gather of the players with nothing new but their movement (cvar sv_net_pull_roster).
static var _roster: FcNetPullRoster = null
static var _native: Object = null
static var _native_tried := false
static var _min_columns := 0
static var _move_extra := 0
## State columns in every row of [member _moves] (the first player's; another width pulls alone).
static var _columns := 0
static var _weapon_stride := 0
static var _out_stride := 0
static var _sent_ids: Array[StringName] = []
static var _sent := false
static var _moves := PackedFloat64Array()
static var _weapons := PackedFloat64Array()
static var _ids: Array[StringName] = []
static var _nets: Array[Object] = []
## [code]net_fitted[/code] per row, from the script (gs-sim has no attachment table).
static var _fitted := PackedInt64Array()
## [code][crouch_fraction, modifiers, fitted, reloading, switching][/code] per row, for [code]pull_apply[/code].
static var _extras := PackedFloat64Array()
## The tracked nets' handles this tick, and [code][pitch, stamina, stamina_exhausted, stamina_delay_left, modifiers][/code]
## per handle, for [code]pull_resident[/code].
static var _handles := PackedInt64Array()
static var _loose := PackedFloat64Array()
## [code][yaw, pitch][/code] of each tracked net's command and its handle, for [code]write_aims[/code].
static var _angles := PackedFloat64Array()
static var _aim_handles := PackedInt64Array()
## The players gs-sim reads itself: handle, state row, [code][yaw, pitch][/code] and movement state, for [code]pull_states[/code].
static var _state_table: Object = null
static var _state_handles := PackedInt64Array()
static var _state_slots := PackedInt32Array()
static var _state_views := PackedFloat64Array()
static var _states: Array[GSFpsState] = []
## The nets whose view gs-sim keeps ([code]FcWalkViews[/code]): handle, state row and player, for [code]write_aims_left[/code].
static var _owed_handles := PackedInt64Array()
static var _owed_slots := PackedInt32Array()
static var _owed: Array[Object] = []
## Whether the last [method pull_all] left nobody to pull alone, so no net of its bridge has a pull to ask about that tick.
static var settled := false
static var _no_hold := PackedFloat64Array(FcNetPullNative._NO_HOLD)


## gs-sim's [code]GSSimFpsNetPullBatch[/code] when the library has it, else null (said once in the log). Made once.
static func native() -> Object:
	if not _native_tried:
		_native_tried = true
		if not ClassDB.class_exists(&"GSSimFpsNetPullBatch") or not ClassDB.class_has_method(&"GSSimFpsNetPullBatch", &"pull"):
			GSLog.warn(CHANNEL, "gs-sim has no GSSimFpsNetPullBatch (library missing or older): sv_net_pull_batch is on but each player pulls alone in script")
		else:
			_native = ClassDB.instantiate(&"GSSimFpsNetPullBatch")
			_min_columns = _native.min_columns()
			_move_extra = _native.move_extra()
			_weapon_stride = _native.weapon_stride()
			_out_stride = _native.out_stride()
			# The rows [method _gather] builds: 10 values then the 4 wire widths after the state's columns.
			if _move_extra != 14 or _weapon_stride != 9 or _out_stride != 11:
				GSLog.warn(CHANNEL, "gs-sim's GSSimFpsNetPullBatch rows are not this game's; each player pulls alone")
				_native = null
			# The apply row [method _gather] builds: 5 values.
			_can_apply = _native != null and ClassDB.class_has_method(&"GSSimFpsNetPullBatch", &"pull_apply") \
					and _native.apply_extra() == 5
			# [method _gather_resident]'s row: 5 values, the crouch read from the state's columns.
			_can_reside = _native != null and ClassDB.class_has_method(&"GSSimFpsNetPullBatch", &"pull_resident") \
					and _native.loose_stride() == 5 and _native.resident_columns() <= GSFpsStateColumns.STRIDE
			# [method Row.sync_rest]'s row: 13 values.
			_can_rest = _can_reside and ClassDB.class_has_method(&"GSSimFpsNetPullBatch", &"write_rest") \
					and _native.rest_stride() == 13
			_can_state = _can_reside and ClassDB.class_has_method(&"GSSimFpsNetPullBatch", &"pull_states")
	return _native


## Whether gs-sim writes the batch's fields ([member apply_native] and a library with [code]pull_apply[/code]); with the
## cvar on and an older library, says once that the script writes them.
static func applies_natively() -> bool:
	if not apply_native or native() == null:
		return false
	if not _can_apply and not _apply_warned:
		_apply_warned = true
		GSLog.warn(CHANNEL, "gs-sim's GSSimFpsNetPullBatch has no pull_apply for this game: sv_net_pull_apply_native is on but the script writes the fields")
	return _can_apply


## Whether gs-sim keeps the players' rows ([member resident] and a library with [code]pull_resident[/code]).
static func resides() -> bool:
	if not resident or not apply_native or native() == null:
		return false
	if not _can_reside and not _reside_warned:
		_reside_warned = true
		GSLog.warn(CHANNEL, "gs-sim's GSSimFpsNetPullBatch has no pull_resident for this game: sv_net_pull_resident is on but every row is packed each tick")
	return _can_reside


## Whether gs-sim writes the rest of a kept player's pull too ([member rest_native], over [method resides]).
static func rests() -> bool:
	if not rest_native or not resides():
		return false
	if not _can_rest and not _rest_warned:
		_rest_warned = true
		GSLog.warn(CHANNEL, "gs-sim's GSSimFpsNetPullBatch has no write_rest for this game: sv_net_pull_rest_native is on but the script writes the vitals and flags")
	return _can_rest


## Whether gs-sim reads the kept players' movement from their motor rows ([member states_native], over [method resides]).
static func reads_states() -> bool:
	if not states_native or not resides():
		return false
	if not _can_state and not _state_warned:
		_state_warned = true
		GSLog.warn(CHANNEL, "gs-sim's GSSimFpsNetPullBatch has no pull_states: sv_net_pull_states_native is on but the script hands over every player's movement")
	return _can_state


## Registers the switch on a module ([param add_cvar]: [method GSModule.add_cvar]).
static func bind_cvars(add_cvar: Callable) -> void:
	add_cvar.call("sv_net_pull_batch", "1" if enabled else "0",
		"1: every player's movement and weapon fields are pulled in one gs-sim call a tick where its library has GSSimFpsNetPullBatch (bit for bit with the per-player pulls; needs sv_net_pull_native, sv_net_pull_weapons_native and sv_net_pull_content_native on); 0: each player pulls alone",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_enabled)
	add_cvar.call("sv_net_pull_apply_native", "1" if apply_native else "0",
		"1: gs-sim also writes the batched players' movement and weapon net fields (GSSimFpsNetPullBatch.pull_apply, bit for bit with the script); 0: the script writes them",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_apply_native)
	add_cvar.call("sv_net_pull_resident", "1" if resident else "0",
		"1: gs-sim keeps each player's weapon row and last written net fields between ticks, so a pull hands over his movement and sets what changed (GSSimFpsNetPullBatch.pull_resident; needs sv_net_pull_apply_native); 0: every row is packed and every field set each pull",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_resident)
	add_cvar.call("sv_net_pull_rest_native", "1" if rest_native else "0",
		"1: gs-sim also writes the kept players' vitals, flags and points and their identities' relevance and aim, when one changed (GSSimFpsNetPullBatch.write_rest and write_aims; needs sv_net_pull_resident); 0: the script writes them every pull",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_rest_native)
	add_cvar.call("sv_net_pull_states_native", "1" if states_native else "0",
		"1: gs-sim reads the kept players' movement from the motor rows it already holds (GSSimFpsNetPullBatch.pull_states; needs sv_net_pull_resident and sv_native_tick), but for a player the script moved since; 0: the script hands over every player's columns",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_states_native)
	add_cvar.call("sv_net_pull_roster", "1" if FcNetPullRoster.enabled else "0",
		"1: gs-sim gathers the pulls of the players whose weapon and vitals are as last written itself (GSSimNetPullRoster; needs sv_net_pull_states_native and sv_net_pull_rest_native); 0: the script gathers every player's",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_roster)


static func _set_enabled(_old: String, new_value: String) -> void:
	enabled = new_value.to_float() >= 0.5


static func _set_apply_native(_old: String, new_value: String) -> void:
	apply_native = new_value.to_float() >= 0.5


static func _set_resident(_old: String, new_value: String) -> void:
	resident = new_value.to_float() >= 0.5


static func _set_rest_native(_old: String, new_value: String) -> void:
	rest_native = new_value.to_float() >= 0.5


static func _set_states_native(_old: String, new_value: String) -> void:
	states_native = new_value.to_float() >= 0.5


static func _set_roster(_old: String, new_value: String) -> void:
	FcNetPullRoster.enabled = new_value.to_float() >= 0.5


## Whether [method pull_all] runs at all: the cvar, the three per-player native cvars it stands in for, and the library.
static func active() -> bool:
	return enabled and FcNetPullNative.enabled and FcNetPullWeapons.weapons_enabled and FcNetPullWeapons.content_enabled \
			and native() != null


## Empties the last tick's gathered rows.
static func _clear_rows() -> void:
	_moves.clear()
	_weapons.clear()
	_ids.clear()
	_nets.clear()
	_fitted.clear()
	_extras.clear()
	_handles.clear()
	_loose.clear()
	_angles.clear()
	_aim_handles.clear()
	_owed_handles.clear()
	_owed_slots.clear()
	_owed.clear()
	_state_handles.clear()
	_state_slots.clear()
	_state_views.clear()
	_states.clear()
	_state_table = null
	_columns = 0


## Pulls every net in [param nets] whose [code]batch_wants(tick)[/code] says so, in one gs-sim call, then the rest of
## each one's pull ([method _pull_rests]) and marks [param tick] pulled. Returns how many it pulled; the rest are left alone.
# native-twin: GSSimFpsNetPullBatch.pull_resident
static func pull_all(nets: Array, tick: int) -> int:  # perf-lint: allow untyped_array callers pass plain and typed net lists (parity suite + bridge)
	settled = false
	if not active():
		return 0
	_clear_rows()
	var keeps := resides()
	var natively := applies_natively()
	var by_state := keeps and reads_states()
	# One answer per bridge: every player on it asks about the same snapshot.
	var bridge: Object = null
	var due := true
	# Fine laps (a recording): the script's gather (nb_gather), gs-sim's call and its writes (nb_call); np_* are the rest.
	var lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var mine := nets
	if _roster == null:
		_roster = FcNetPullRoster.new()  # perf-lint: allow alloc once per run, on the first pull
	_roster.taken = 0
	if by_state and rests():
		_sync_wire()
		mine = _roster.pull(nets, tick, _native, GSFpsNetSync.timer_scale)
		state_pulls += _roster.taken
	var wanted := 0
	for net: Object in mine:
		if net.bridge != bridge:
			bridge = net.bridge
			due = bridge == null or bridge.snapshot_due()
		if net.batch_wants(tick, due):
			wanted += 1
			if keeps:
				_gather_resident(net, by_state)
			else:
				_gather(net, natively)
	if _nets.is_empty():
		settled = wanted == 0
		if _roster.taken > 0:
			FcNativePhases.tally(FcNativePhases.SNAPSHOTS, true)
		return _roster.taken
	if lap != 0: lap = FcFrameProbe.lap(&"nb_gather", lap)
	_sync_wire()
	var t_pull := Time.get_ticks_usec() if FcNativePhases.timing else 0
	if keeps:
		if not _state_handles.is_empty():
			_pull_states()
		if not _handles.is_empty() and _native.pull_resident(_handles, _moves, _columns, _loose, GSFpsNetSync.timer_scale) != _handles.size():
			push_error("GSSimFpsNetPullBatch.pull_resident wrote nobody; these players pull alone this tick")
			return 0
	elif natively:
		if _native.pull_apply(_nets, _moves, _columns, _weapons, _ids, GSFpsNetSync.timer_scale, _extras) != _nets.size():
			push_error("GSSimFpsNetPullBatch.pull_apply wrote nobody; these players pull alone this tick")
			return 0
	else:
		var out: PackedInt64Array = _native.pull(_moves, _columns, _weapons, _ids, GSFpsNetSync.timer_scale)
		if out.size() != _nets.size() * _out_stride:
			return 0
		for i in _nets.size():
			_apply(_nets[i], out, i * _out_stride, _fitted[i])
	if t_pull != 0:
		FcNativePhases.native_us[FcNativePhases.US_PULL] += Time.get_ticks_usec() - t_pull
	if lap != 0: FcFrameProbe.lap(&"nb_call", lap)
	FcNativePhases.tally(FcNativePhases.SNAPSHOTS, true)
	_pull_rests(tick)
	settled = wanted == _nets.size()
	return _nets.size() + _roster.taken


## Has gs-sim pull the players whose motor rows it holds, and appends the movement of those it left (moved by the script
## since) for [code]pull_resident[/code].
static func _pull_states() -> void:
	var left: PackedInt32Array = _native.pull_states(_state_table, _state_handles, _state_slots, _state_views, GSFpsNetSync.timer_scale)
	for i in left:
		_push_movement(_state_handles[i], _states[i])
	state_pulls += _state_handles.size() - left.size()
	_state_table = null


## The pulls past movement and weapon of the players just batched: gs-sim's where [method rests], with the owner's exact
## copy and carry mask still the script's for a player somebody plays; else each one's [code]_pull_rest[/code].
static func _pull_rests(tick: int) -> void:
	var fine := FcFrameProbe.fine
	var natively := rests()
	for net: Object in _nets:
		net._batched_tick = tick
		var row: Row = net._pull_row
		if not (natively and row.sync_rest(net)):
			if row != null:
				row.flags = -1
			net._pull_rest(fine, FcFrameProbe.lap_start() if fine else 0)
		elif row.owner_peer != 0:
			net._pull_exact(net.player.controller.state)
			net.net_carry = net._carry.mask(net.player.arsenal)
			net.net_carry_hi = net._carry.hi
	if natively:
		var lap := FcFrameProbe.lap_start() if fine else 0
		if not _owed.is_empty():
			var left: PackedInt32Array = _native.write_aims_left(FcWalkViews.table, _owed_handles, _owed_slots)
			for i in left:
				_push_aim(_owed_handles[i], _owed[i])
			FcWalkViews.used += _owed.size() - left.size()
		var _set: int = _native.write_aims(_aim_handles, _angles)
		if fine: FcFrameProbe.lap(&"np_rest", lap)


## Appends [param net]'s movement for his row in gs-sim, tracking him on his first; nothing where [method _gather] would not.
static func _gather_resident(net: Object, by_state: bool) -> void:
	var player: Object = net.player
	var rig: AwWeaponRig = player.weapons
	if rig == null or rig.arsenal == null:
		return
	var wire: PackedFloat64Array = net._native_pull._wire_for(net) if net.hold_subquantum else _no_hold
	if wire.is_empty():
		return
	var state: GSFpsState = player.controller.state
	var f: PackedFloat64Array = state._f
	if _columns == 0 and f.size() >= _min_columns:
		_columns = f.size()
	if f.size() != _columns:
		return
	var row: Row = net._pull_row
	if row == null:
		row = Row.new(_native, net)
		net._pull_row = row
	if wire != row.wire:
		row.wire = wire
		_native.write_wire(row.handle, wire)
	row.sync(rig, player.arsenal, player.windup)
	if not (by_state and _push_state(row.handle, player.state_row, state, f[GSFpsStateColumns.YAW])):
		_push_movement(row.handle, state)
	if player._view_owed and FcWalkViews.held_by(_native, &"write_aims_left", player.state_row._table):
		_owed_handles.append(row.handle)
		_owed_slots.append(player.state_row.slot)
		_owed.append(player)
	else:
		_push_aim(row.handle, player)
	_nets.append(net)


## Appends a player gs-sim can read from [param state_row]'s motor row; false for one with no row, or whose stamina or
## modifiers the motor columns do not carry.
static func _push_state(handle: int, state_row: Object, state: GSFpsState, yaw: float) -> bool:
	if state_row.slot < 0 or state_row._table == null or state.stamina != 1.0 or state.stamina_exhausted \
			or state.stamina_delay_left != 0.0 or not state.modifiers.is_empty():
		return false
	if _state_table == null:
		_state_table = state_row._table
	if state_row._table != _state_table:
		return false
	_state_handles.append(handle)
	_state_slots.append(state_row.slot)
	_state_views.append(yaw)
	_state_views.append(state.pitch)
	_states.append(state)
	return true


## Appends [param state]'s columns and loose values for the net row [param handle].
static func _push_movement(handle: int, state: GSFpsState) -> void:
	_handles.append(handle)
	_moves.append_array(state._f)
	_loose.append(state.pitch)
	_loose.append(state.stamina)
	_loose.append(1.0 if state.stamina_exhausted else 0.0)
	_loose.append(state.stamina_delay_left)
	_loose.append(GSFpsNetSync.pack_modifiers(state) if not state.modifiers.is_empty() else 0)


## Appends [param player]'s own view for the net row [param handle].
static func _push_aim(handle: int, player: Object) -> void:
	if player._view_owed:
		player.take_view()
	var command: GSWeaponCommand = player._command
	_aim_handles.append(handle)
	_angles.append(command.yaw)
	_angles.append(command.pitch)


## Appends [param net]'s rows (and its apply row where gs-sim writes the fields, [param natively]), or nothing where
## only its own pull can decide.
static func _gather(net: Object, natively: bool) -> void:
	var player: Object = net.player
	var rig: AwWeaponRig = player.weapons
	if rig == null or rig.arsenal == null:
		return
	var wire: PackedFloat64Array = net._native_pull._wire_for(net) if net.hold_subquantum else PackedFloat64Array(FcNetPullNative._NO_HOLD)
	if wire.is_empty():
		return
	var state: GSFpsState = player.controller.state
	var f: PackedFloat64Array = state._f
	if _columns == 0 and f.size() >= _min_columns:
		_columns = f.size()
	if f.size() != _columns:
		return
	net._pull_row = null
	var held_velocity: Vector3 = net.net_velocity
	_moves.append_array(f)
	# One value at a time: a literal row would be a new array per player per tick.
	_moves.append(1.0 if state.crouch_held else 0.0)
	_moves.append(state.stamina)
	_moves.append(1.0 if state.stamina_exhausted else 0.0)
	_moves.append(state.stamina_delay_left)
	_moves.append(state.pitch)
	_moves.append(held_velocity.x)
	_moves.append(held_velocity.y)
	_moves.append(held_velocity.z)
	_moves.append(net.net_yaw)
	_moves.append(net.net_pitch)
	_moves.append_array(wire)
	var a := rig.arsenal
	var slot := a.current()
	var has := slot != null
	_weapons.append(a.current_slot())
	_weapons.append(1.0 if has else 0.0)
	_weapons.append(slot.fire_mode_index if has else 0)
	_weapons.append(slot.magazine if has else 0)
	_weapons.append(a.ammo().count(slot.def.ammo_type) if has else 0)
	_weapons.append(rig.fire_seq)
	_weapons.append(rig.fire_kind)
	_weapons.append(rig.charge_shown)
	_weapons.append(player.windup)
	var arsenal: GSWeaponArsenal = player.arsenal
	var held: GSWeaponDef = arsenal.current_def() if arsenal != null else null
	_ids.append(held.id if held != null else &"")
	var fitted := FcNetPullWeapons.fitted_code(a, slot)
	_fitted.append(fitted)
	if natively:
		_extras.append(state.crouch_fraction)
		_extras.append(GSFpsNetSync.pack_modifiers(state) if not state.modifiers.is_empty() else 0)
		_extras.append(fitted)
		_extras.append(1.0 if a.is_reloading() else 0.0)
		_extras.append(1.0 if a.is_switching() else 0.0)
	_nets.append(net)


## Writes row [param o] of [param out] into [param net], as FcNetPullNative.pull and FcNetPullWeapons.pull_weapons do.
static func _apply(net: Object, out: PackedInt64Array, o: int, fitted: int) -> void:
	var state: GSFpsState = net.player.controller.state
	var f: PackedFloat64Array = state._f
	var hold := out[o + 2]
	net.net_position = Vector3(f[0], f[1], f[2])
	if (hold & 1) == 0:
		net.net_velocity = Vector3(f[3], f[4], f[5])
	if (hold & 2) == 0:
		net.net_yaw = f[12]
	if (hold & 4) == 0:
		net.net_pitch = state.pitch
	net.net_crouch = state.crouch_fraction
	net.net_flags = out[o]
	net.net_modifiers = GSFpsNetSync.pack_modifiers(state) if not state.modifiers.is_empty() else 0
	net.net_timers2 = out[o + 1]
	var a: GSWeaponArsenal = net.player.weapons.arsenal
	net.net_slot = out[o + 3]
	net.net_fitted = fitted
	net.net_fire_mode = out[o + 4]
	net.net_magazine = out[o + 5]
	net.net_reserve = out[o + 6]
	net.net_reloading = a.is_reloading()
	net.net_switching = a.is_switching()
	net.net_fire_seq = out[o + 7]
	net.net_fire_kind = out[o + 8]
	net.net_charge = out[o + 9]
	net.net_weapon = out[o + 10]


## Hands gs-sim the wire table when Roles has rebuilt it (every build is a new array).
static func _sync_wire() -> void:
	var ids := Roles.wire_ids()
	if not _sent or not is_same(ids, _sent_ids):
		_native.set_wire_ids(ids)
		_sent_ids = ids
		_sent = true
