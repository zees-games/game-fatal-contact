extends "headless_walk_views_parity.gd"
## Movement pulled from the motor rows gs-sim holds (cvar sv_net_pull_states_native): the settled suite's match with every
## net_* field read after each tick's pull, with the script handing the columns over and with gs-sim reading them, to the bit.

const STATE_SECTIONS := 1
const STATE_CHECKS := 5

var _fields: Array[StringName] = []


func _run() -> void:
	print("game-fatal-contact: movement pulled from gs-sim's motor rows is the script's to the bit")
	_entered += 1
	var was := _cvars()
	var was_states: bool = FcNetPullBatch.states_native
	_check(FcNetPullBatch.reads_states(), "gs-sim reads the kept players' movement (GSSimFpsNetPullBatch.pull_states)")
	FcNetPullBatch.states_native = false
	var script := await _pulls()
	FcNetPullBatch.states_native = true
	var read := await _pulls()
	FcNetPullBatch.states_native = was_states
	_restore(was)
	_check(script[0].size() == int(SECONDS * TICK_RATE) and _pulled > 0, "the match was played and pulled (%d ticks, %d pulls)" % [script[0].size(), _pulled])
	_check(read[0] == script[0], "every net field is the script's to the bit", "first differing tick %d" % _first_diff(script[0], read[0]))
	_check(script[1] == 0, "with it off gs-sim read nobody (%d)" % script[1])
	_check(read[1] > 0, "with it on it did (%d movement pulls)" % read[1])
	_completed += 1
	_report_sections(_entered, _completed, STATE_SECTIONS, STATE_CHECKS)


## One match: [digests, movement pulls gs-sim read for itself].
func _pulls() -> Array:
	var before: int = FcNetPullBatch.state_pulls
	var played := await _match()
	return [played[0], FcNetPullBatch.state_pulls - before]


func _watch(game: FcGame, players: Array, tick_index: int, row: PackedFloat64Array) -> void:
	super(game, players, tick_index, row)
	if _fields.is_empty():
		for p in _nets[0].get_property_list():
			# net_vars lists the net's own GSNetVar objects: their bytes are instance ids, new in every match.
			if (p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE) and String(p.name).begins_with("net_") and p.name != "net_vars":
				_fields.append(StringName(p.name))
	for net: FcPlayerNet in _nets:
		for field in _fields:
			var _a := row.append(hash(var_to_bytes(net.get(field))))
