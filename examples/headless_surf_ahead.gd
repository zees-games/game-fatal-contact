extends "imported_base.gd"

const FcMode := preload("../game/fc_mode.gd")
const FcBots := preload("../game/fc_bots.gd")
const FcSurf := preload("../game/fc_surf.gd")

## The surf pilot's look-ahead in GameSpice Sim against the script it stands in for, on a shipped map's ramps: every
## command, state and forecast to the bit. Without the library (or below API 69) there is nothing to compare, and it says so.

const TICK_RATE := 66
const RIDE_MAP := &"surf_ski_2"
const SECTIONS := 1
const CHECKS := 6
## Ticks ridden down each edge, and how far beside the lip the off-line rides start (they make the pilot veto).
const RIDE_TICKS := 400
const OFFSETS: Array[Vector3] = [Vector3.ZERO, Vector3(0.6, 0.0, 0.3), Vector3(-0.9, 0.2, -0.5)]

var _surf: FcSurf = null
var _forecasts := 0
var _vetoes := 0
var _drove := 0
var _usec := [0, 0, 0]


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	if FcMap.imported_ids().is_empty() or FcMap.by_id(RIDE_MAP) == null:
		print("no imported maps - nothing to check")
		get_tree().quit(0)
		return
	if not ClassDB.class_exists(&"GSSimAhead"):
		print("no GSSimAhead in this build - nothing to compare")
		get_tree().quit(0)
		return
	FcMap.use_worlds = false
	_section("the look-ahead in GameSpice Sim is the script's, to the bit")
	_game = FcGame.new()
	_game.tick_rate = TICK_RATE
	_game.headless = true
	_game.is_authority = true
	_game.register_service = false
	_game.mode = FcMode.free_for_all(4)
	add_child(_game)
	var setup := _game.setup(FcMap.by_id(RIDE_MAP))
	var _added := _game.add_player(1, "a")
	var world := FcBots.world_for(_game)
	var _first := world.route(Vector3.ZERO, Vector3.ONE)
	var frames := 0
	while world.is_route_pending() and frames < 3000:
		await get_tree().process_frame
		frames += 1
	_surf = world.surf_for_map() if setup.ok else null
	var edges: Array = _surf.edges.filter(func(e: FcSurf.Edge) -> bool: return e.linked) if _surf != null else []
	_check(not edges.is_empty(), "%s has linked ride edges (%d)" % [RIDE_MAP, edges.size()])
	var native := 0
	var same := 0
	var rides := 0
	for edge: FcSurf.Edge in edges:
		for offset in OFFSETS:
			rides += 1
			var ran := _compare(edge, offset)
			native += int(ran[0])
			same += int(ran[1])
		await get_tree().process_frame
	_check(native == rides, "every ride's futures ran natively (%d of %d)" % [native, rides])
	_check(same == rides, "every ride is the same in both (%d of %d)" % [same, rides])
	_check(_forecasts > 0, "the rides looked ahead (%d ticks)" % _forecasts)
	if ClassDB.class_exists(&"GSSimSurfPilot"):
		_check(_drove > 0, "gs-sim drove whole pilots (%d ticks)" % _drove)
	else:
		_check(_drove == 0, "no GSSimSurfPilot in this build, every pilot is the script's")
	_check(_vetoes > 0, "and some were vetoed (%d ticks tried)" % _vetoes)
	print("  cost  rides with the look-ahead in script %.1f ms, native %.1f ms, the whole pilot native %.1f ms (%d ticks)"
		% [_usec[0] / 1000.0, _usec[1] / 1000.0, _usec[2] / 1000.0, _drove])
	_done()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## Rides [param edge] from [param offset] beside its lip three times: in script, with native look-aheads, and with
## the whole pilot native (where the library has it): [ran natively, the same].
func _compare(edge: FcSurf.Edge, offset: Vector3) -> Array:
	var riders: Array[GSBotSurfPilot] = []
	var states: Array[GSFpsState] = []
	for way in 3:
		var controller: Variant = _game.player_for(1).controller
		controller.teleport(edge.from + offset, edge.course.start_yaw, 0.0)
		var rider := GSBotSurfPilot.new().share_cache(edge.cache)
		rider.horizon = edge.cache.horizon
		rider.sim = _surf._sim_for(edge, controller)
		rider.tracking = false
		rider.score = edge.course.score
		rider.native_ahead = way > 0
		rider.native_drive = way == 2
		rider.reset()
		riders.append(rider)
		states.append(controller.state.duplicate_state())
	var ran := false
	for t in RIDE_TICKS:
		var event := [0, 0, 0]
		for i in 3:
			var began := Time.get_ticks_usec()
			var cmd: GSFpsCommand = riders[i].command(states[i])
			_usec[i] += Time.get_ticks_usec() - began
			event[i] = riders[i].sim.step(states[i], cmd)
		_drove += int(riders[2]._drive != null)
		ran = ran or (riders[1]._ahead_ok and riders[1].sim._ahead != null)
		var why := _difference(riders, states, event)
		if why != "":
			print("        edge %d from %s, tick %d: %s" % [edge.id, offset, t, why])
			return [ran, false]
		if event[0] != 0:
			break
	_forecasts += riders[1].lookahead_ticks
	_vetoes += riders[1].veto_ticks
	return [ran, true]


## The first thing the two rides differ in, or nothing.
func _difference(riders: Array[GSBotSurfPilot], states: Array[GSFpsState], event: Array) -> String:
	if event[0] != event[1] or event[0] != event[2]:
		return "event %s" % [event]
	for p: Dictionary in states[0].get_property_list():
		if not (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var a: Variant = states[0].get(p["name"])
		var b: Variant = states[1].get(p["name"])
		var c: Variant = states[2].get(p["name"])
		if not (a is Object) and (var_to_bytes(a) != var_to_bytes(b) or var_to_bytes(a) != var_to_bytes(c)):
			return "state.%s %s, native %s, driven %s" % [p["name"], a, b, c]
	for name: StringName in [&"_pred_p", &"_pred_v", &"_pred_head", &"_override", &"_override_left", &"_end_event",
			&"checks", &"vetoes", &"hopeless", &"resyncs", &"lookahead_ticks", &"veto_ticks"]:
		if var_to_bytes(riders[0].get(name)) != var_to_bytes(riders[1].get(name)):
			return "pilot %s" % name
	for name: StringName in [&"checks", &"vetoes", &"hopeless", &"resyncs", &"lookahead_ticks", &"veto_ticks"]:
		if riders[0].get(name) != riders[2].get(name):
			return "driven pilot %s %s, script %s" % [name, riders[2].get(name), riders[0].get(name)]
	return ""
