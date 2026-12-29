extends Node
## The course's headless check: a loopback dedicated server, scripted bots, the whole course twice. Every command must reach
## the bots and the second run must move them as the first. Quits 0 or 1. Real time, about three minutes.
##
## Usage: godot --headless --path . res://tools/motion_course/check.tscn

const LoopbackServer := preload("../loopback_server.gd")
const Course := preload("course.gd")
const FcGame := preload("../../game/fc_game.gd")
const FcMap := preload("../../maps/fc_map.gd")

const PORT := 27793
const BOTS := 3
const RATE := 60
## Metres two runs may differ by at any course tick.
const ALIKE := 0.1

var _game: FcGame = null
var _module: Node = null
var _driver: Node = null
## Course tick -> per bot [position, yaw, health, alive, crouch fraction].
var _run: Dictionary = {}
var _events := 0
var _failed := 0


func _ready() -> void:
	_go.call_deferred()


func _go() -> void:
	var data := "user://motion_course_check"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(data))
	_game = FcGame.new()
	_game.name = "Arena"
	_game.tick_rate = RATE
	_game.score_limit = 0
	_game.time_limit_sec = 0.0
	_game.warmup_sec = 0.0
	_game.headless = true
	_game.mode_id = &"ffa"
	_game.register_service = true
	add_child(_game)
	var _set := _game.setup(FcMap.by_id(Course.MAP))
	var config := LoopbackServer.config("motion course", PORT, data, "error")
	var server: Object = await LoopbackServer.boot(self, config, "motion_course check")
	if server == null:
		get_tree().quit(1)
		return
	_module = server.modules.get_module("arena")
	var quota: Object = _module.get("_bot_quota")
	if quota != null and quota.mode_cvar != null:
		quota.mode_cvar.force_set("fixed")
		quota.quota_cvar.force_set(str(BOTS))
		quota.empty_cvar.force_set("1")
	for i in BOTS:
		_module.bridge.add_bot("Course %d" % (i + 1))
	_game.start(0)
	var script: Script = load("res://tools/motion_course/driver.gd")
	if script == null or not script.can_instantiate():
		printerr("FAIL: driver.gd does not load")
		get_tree().quit(1)
		return
	_driver = script.call(&"install", _module.bridge, _game)
	_driver.connect(&"event_fired", func(_bot: int, _event: StringName, _at: int) -> void: _events += 1)
	# After the driver's own connection: what is read is what the tick before left.
	_module.bridge.connect(&"bots_due", _sample)

	var runs: Array[Dictionary] = []
	for n in 2:
		_run = {}
		_events = 0
		_driver.call(&"start")
		var deadline := Time.get_ticks_msec() + int((Course.length() / float(RATE) + 30.0) * 1000.0)
		while not _driver.call(&"finished") and Time.get_ticks_msec() < deadline:
			await get_tree().create_timer(0.5).timeout
		_check(_driver.call(&"finished"), "run %d reaches the end of the course" % (n + 1))
		_check(_events == BOTS * 3, "run %d fires 2 hits and 1 death per bot (%d events)" % [n + 1, _events])
		runs.append(_run)

	_judge(runs[0])
	_compare(runs[0], runs[1])
	print("motion course check: %s (%d failed)" % ["PASS" if _failed == 0 else "FAIL", _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _sample(_tick: int) -> void:
	var at: int = _driver.call(&"course_tick")
	if at < 0 or at >= Course.length():
		return
	var nets: Dictionary = _module.bridge.get("_behaviours")
	var row: Array = []
	for id: int in _module.bridge.bot_ids():
		var player: Object = nets[id].player
		var state: Object = player.controller.state
		row.append([state.position, state.yaw, player.health.health, player.health.alive, state.crouch_fraction,
				state.wall_run_time >= 0.0, state.slide_time >= 0.0])
	_run[at] = row


func _check(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_failed += 1


## What bot [param bot] did over one segment: moved (end - start, in the spot's frame: x right, z back), path length, top rise,
## total turn in degrees, most crouched, lowest health, alive at the end, died at any tick.
func _summary(run: Dictionary, segment: Dictionary, bot: int) -> Dictionary:
	var spot_yaw := float(Course.SPOTS[segment.spot].yaw)
	var out := {"moved": Vector3.ZERO, "path": 0.0, "rise": 0.0, "turn": 0.0, "crouch": 0.0, "health": INF, "alive": true, "died": false, "y": 0.0,
			"wall": 0, "slide": 0}
	var first: Array = []
	var last: Array = []
	for at in range(int(segment.start), int(segment.start) + int(segment.ticks)):
		if not run.has(at):
			continue
		var now: Array = run[at][bot]
		if first.is_empty():
			first = now
		else:
			out.path += Vector2(now[0].x - last[0].x, now[0].z - last[0].z).length()
			out.turn += absf(wrapf(now[1] - last[1], -180.0, 180.0))
		last = now
		out.rise = maxf(out.rise, now[0].y - first[0].y)
		out.crouch = maxf(out.crouch, now[4])
		out.health = minf(out.health, now[2])
		out.alive = now[3]
		out.wall += int(now[5])
		out.slide += int(now[6])
		out.died = out.died or not now[3]
	if not first.is_empty():
		out.moved = (last[0] - first[0]).rotated(Vector3.UP, -spot_yaw)
		out.y = last[0].y
	return out


func _judge(run: Dictionary) -> void:
	var by_name: Dictionary = {}
	for segment: Dictionary in Course.segments():
		var s := _summary(run, segment, 0)
		by_name[segment.name] = s
		print("    %-13s moved %s path %.2f rise %.2f turn %.0f crouch %.2f health %.0f alive %s y %.2f wall %d slide %d" % [
				segment.name, "(%.2f, %.2f, %.2f)" % [s.moved.x, s.moved.y, s.moved.z], s.path, s.rise, s.turn, s.crouch,
				s.health, s.alive, s.y, s.wall, s.slide])
	_check(by_name[&"idle"].path < 0.05, "idle stands still")
	_check(by_name[&"walk"].moved.z < -2.0 and by_name[&"walk"].path < by_name[&"run"].path, "walk goes forward, slower than run")
	_check(by_name[&"run"].moved.z < -6.0, "run goes forward")
	_check(by_name[&"back"].moved.z > 4.0, "back goes backwards")
	_check(by_name[&"strafe"].path > 8.0, "strafe moves")
	_check(by_name[&"turn_90"].turn > 80.0, "turn_90 turns")
	_check(by_name[&"turn_180"].turn > 170.0, "turn_180 turns")
	_check(by_name[&"crouch"].crouch > 0.9, "crouch crouches")
	_check(by_name[&"jump"].rise > 0.5, "jump leaves the ground")
	_check(by_name[&"run_jump"].rise > 0.5 and by_name[&"run_jump"].path > 4.0, "run_jump jumps while moving")
	_check(by_name[&"stairs_up"].y > 3.0, "stairs_up ends on top")
	_check(by_name[&"stairs_down"].y < 0.6, "stairs_down ends at the bottom")
	_check(by_name[&"slide"].slide > 20, "slide slides")
	_check(by_name[&"wall_run_left"].wall > 20 and by_name[&"wall_run_right"].wall > 20, "wall_run_left and wall_run_right run on the wall")
	_check(by_name[&"wall_jump"].wall > 10 and by_name[&"wall_jump"].wall < by_name[&"wall_run_left"].wall and by_name[&"wall_jump"].moved.x > 1.0, "wall_jump leaves the wall early and away from it")
	_check(by_name[&"hit"].health < by_name[&"idle"].health and by_name[&"hit"].alive, "hit takes health and leaves the bot alive")
	_check(by_name[&"death"].died, "death kills")


func _compare(a: Dictionary, b: Dictionary) -> void:
	var worst := 0.0
	var where := -1
	var detail := ""
	var shared := 0
	for at: int in a:
		if b.has(at):
			shared += 1
	# Only inside segments: a gap is where the bots are still being put on their spot, from wherever the last run left them.
	for segment: Dictionary in Course.segments():
		var until := int(segment.start) + int(segment.ticks)
		# A killed bot respawns at a point the match draws: nothing after the die event (30 ticks in) is the course's.
		if segment.name == &"death":
			until = int(segment.start) + 30
		for at in range(int(segment.start), until):
			if not (a.has(at) and b.has(at)):
				continue
			for bot in BOTS:
				var apart: float = a[at][bot][0].distance_to(b[at][bot][0])
				if apart > worst:
					worst = apart
					where = at
					detail = ", bot %d: %s vs %s" % [bot, a[at][bot], b[at][bot]]
	_check(shared > Course.length() * 9 / 10, "both runs sampled the course (%d of %d ticks shared)" % [shared, Course.length()])
	_check(worst <= ALIKE, "two runs move alike (worst %.3f m at course tick %d%s)" % [worst, where, detail])
