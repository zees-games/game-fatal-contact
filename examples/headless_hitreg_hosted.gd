extends Node

const FcPresentation := preload("../game/fc_presentation.gd")
const FcSimHost := preload("../game/fc_sim_host.gd")
const FcBindings := preload("../game/fc_bindings.gd")
const FcPlayer := preload("../game/fc_player.gd")

## The owner's recording (3:24, strip_204.20): the hosted solo game (a loopback server process, 32 bots, 66 tick), a scoped rifle, a bot 40-80 m out walking,
## a spark on its body and no hit marker. This plays that game as the owner did: the local player scopes in on the body its own screen draws, holds the
## crosshair on the middle of the torso, and taps. Every tap whose predicted shot hits that bot must come back from the server as a HIT; and a tap
## aimed at the drawn torso should be predicted to hit it. Each tap prints its range, the bot's drawn speed, where the ray passed the torso and both verdicts.

## 31 bots and the player are 32 players, the top of the hosted room's 66-tick tier (`solo_tick_tiers`); one more drops it to 33.
const BOTS := 31
## The drawn body a predicted impact counts on: within this of the feet across, and from the feet to this above them.
const BODY_RADIUS_M := 0.5
const BODY_TOP_M := 2.0
## The video's band; the closest bot in it with a clear line is the one shot.
const NEAR_M := 38.0
const FAR_M := 85.0
const TAPS := 48
## Game time the taps get, counted in the game's ticks, not the wall clock: a loaded test box runs the hosted sim at
## 15-70% of real time, and a wall-clock cap there handed the run a third of the play (4-7 taps of 48 on PH, 2026-11-28).
const RUN_CAP_SEC := 240.0
## The wall clock's own bound on the taps, so a stalled game still ends the run (inside game.sh's MIN_TIMEOUTS 1200 for these suites).
const RUN_WALL_CAP_SEC := 720.0
## Frames scoped and tracking the drawn torso before the tap (the scope settles), and frames after it for the server's HIT.
const TRACK_FRAMES := 24
const CONFIRM_SEC := 0.6
## How close the predicted ray must pass the drawn torso's centre for the tap to count as aimed there.
const AIMED_M := 0.12
## Spread (degrees) the local player waits under before the tap, as a player waits for the reticle to settle: the server
## scatters the pellet by it and the client judges the base ray, so a tap at 0.778 deg (bloom, flinch) passed 0.13 m over
## a torso the client drew hit (hosted_gd tap 6, PH 2026-12-06).
const STEADY_DEG := 0.05
## Game time the local player waits at one spot with no clear bot in the band before it asks the server for `!kill` and a
## new spawn: it never walks, and a spawn with no long line held a hosted_gd run there for 14034 of 15920 ticks (14 taps
## of 48, PH 2026-12-06).
const STUCK_SEC := 12.0
## Game time with no late input report before a tap, and the most the input clock may be off its steered lead (ticks): a
## command that reaches the server after its tick is discarded, and the tap the client drew vanishes (a server running at
## 2-3 ticks of wall time per tick, or a clock still finding its lead right after the join, lost 6-17 of 48 taps).
const CLOCK_QUIET_SEC := 0.5
const CLOCK_LEAD_TICKS := 4.0
var _late_reports := -1
var _late_report_tick := 0

var _checks := 0
var _failed := 0
var _client: Node = null
var _shot: GSShot = null
var _confirmed: Dictionary = {}
## The server's HITs by "victim:shot tick": a tap is confirmed only by a HIT naming its own tick, never by the next one
## that lands on the same bot.
var _confirmed_shots: Dictionary = {}
## HITs that named no shot tick, and HITs naming a tick no tap was drawn on.
var _untagged := 0
## Every HIT's shot tick by victim, in arrival order, so an "other-tap" row can say which tick the server named.
var _hit_ticks: Dictionary = {}
## The client tick each "victim:shot tick" HIT arrived on, and the shot ticks of the HITs that killed each victim.
var _hit_arrived: Dictionary = {}
var _lethal_ticks: Dictionary = {}
var _unseen_taps := 0
## "shot debug" lines the server logged for the local player: a matcher that no longer reads the log format finds none.
var _server_shot_lines := 0
## Taps the server had not confirmed inside CONFIRM_SEC, judged again once the run ends ([method _judge_open_taps]).
var _open_taps: Array[Dictionary] = []
## Ticks after a kill a tap at the same bot is still at its corpse: the client draws the bot alive until the kill comes
## back, at most a delivery window (2 x CONFIRM_SEC), and a respawn takes longer than that.
const CORPSE_SEC := 1.2


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings(_suite())
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())


## This run's name, for its scratch settings and its last line.
func _suite() -> String:
	return "headless_hitreg_hosted"


## Server cvars (`name=value`) the hosted server is started with; a variant names its own.
func _server_cvars() -> PackedStringArray:
	return PackedStringArray()


static func angles_to(from: Vector3, to: Vector3) -> Vector2:
	var d := (to - from).normalized()
	return Vector2(rad_to_deg(atan2(-d.x, -d.z)), rad_to_deg(asin(d.y)))


## The middle of [param p]'s drawn torso.
static func torso(p: FcPlayer) -> Vector3:
	return p.global_position + Vector3(0.0, p.eye_height() * 0.72, 0.0)


func _run() -> void:
	print("game-fatal-contact: hosted solo, %d bots, scoped taps at a drawn bot %.0f-%.0f m out; server cvars %s" % [BOTS, NEAR_M, FAR_M, _server_cvars()])
	# Its own server log: two suites sharing a box's user dir read each other's server from the shared default.
	FcSimHost.server_log = "user://logs/sim_server_%s.log" % _suite()
	FcSimHost.ask_cvars = _server_cvars() + PackedStringArray(["sv_shot_debug=1", "mp_loadout_allow=primary=tag:scoped"])
	FcSimHost.ask_map = "dm_atrium"
	# Only snipers is the loadout rule now, not a mode (FcModes.LEGACY_IDS).
	FcSimHost.hold_joined_sec = 1.0
	for act in [FcBindings.FIRE, FcBindings.AIM, FcBindings.RELOAD]:
		if not InputMap.has_action(act):
			InputMap.add_action(act)
	if not await _start_client():
		await _end()
		return
	var limit := FcSimHost.BOOT_LIMIT_SEC + FcSimHost.JOIN_LIMIT_SEC + FcSimHost.hold_joined_sec + 60.0
	var built := await _until(func() -> bool: return _client.get("game") != null, limit)
	_check(built, "the hosted client builds")
	if not built:
		await _end()
		return
	var g: Object = _client.get("game")
	var alive := await _until(func() -> bool:
		var p: Object = _client.get("player")
		return p != null and bool(p.call("is_alive")), 60.0)
	_check(alive, "the local player is alive")
	if not alive:
		await _end()
		return
	var bridge: Object = _client.get("bridge")
	_check(bridge != null, "the hosted client has a bridge")
	if bridge == null:
		await _end()
		return
	bridge.connect(&"hit_received", func(info: Dictionary) -> void:
		var v := int(info.get("victim_id", 0))
		_confirmed[v] = int(_confirmed.get(v, 0)) + 1
		var shot_tick := int(info.get("shot_tick", -1))
		if shot_tick < 0:
			_untagged += 1
		(_hit_ticks.get_or_add(v, []) as Array).append(shot_tick)
		if bool(info.get("lethal", false)) and shot_tick >= 0:
			(_lethal_ticks.get_or_add(v, []) as Array).append(shot_tick)
		_hit_arrived["%d:%d" % [v, shot_tick]] = _client_tick(g)
		_confirmed_shots["%d:%d" % [v, shot_tick]] = true)
	print("  tick rate %d, players %d" % [int(g.get("tick_rate")), (g.call("players") as Array).size()])
	await _taps(g)
	_print_server_lines()
	await _end()


## Asks the server for the local player's own `kill` through the chat line's `!` prefix, the one path a client has to a
## console command; the match respawns it at another spawn. 1 when the line went out.
func _ask_respawn() -> int:
	var link: Object = _client.get("link")
	if link == null or not link.has_method("send_chat"):
		return 0
	link.call("send_chat", "!kill", false)
	return 1


## The tick the hosted client is on: its bridge's command tick. A networked client never calls `game.tick`, so its
## `FcGame.current_tick()` stays where the join left it, and every wait timed by it ran to its wall-clock limit instead
## (one tap per 12 s bolt wait, 22 of 24 taps inside the run's wall cap).
func _client_tick(g: Object) -> int:
	var bridge: Object = _client.get("bridge") if _client != null else null
	if bridge != null and bridge.get("net") != null and not bool(bridge.get("net").get("is_server")):
		return int(bridge.get("_tick"))
	return int(g.call("current_tick"))


func _taps(g: Object) -> void:
	var started := Time.get_ticks_msec()
	var started_tick := _client_tick(g)
	var cap_ticks := ceili(RUN_CAP_SEC * maxf(1.0, float(g.get("tick_rate"))))
	# taps, predicted (the client drew a hit), aimed (at the drawn torso), and which of them the server confirmed.
	var tally := {"taps": 0, "predicted": 0, "predicted_confirmed": 0, "aimed": 0, "aimed_predicted": 0, "aimed_confirmed": 0}
	var hooked: Object = null
	# The run's ticks by what the local player was doing, so a short run says where its game time went.
	var spent: Dictionary = {}
	var doing := "tapping"
	var last_tick := started_tick
	var stuck_since := -1
	var respawns_asked := 0
	while (
		int(tally["taps"]) < TAPS and _client_tick(g) - started_tick < cap_ticks
		and Time.get_ticks_msec() - started < int(RUN_WALL_CAP_SEC * 1000.0)
	):
		await get_tree().process_frame
		var now_tick := _client_tick(g)
		spent[doing] = int(spent.get(doing, 0)) + now_tick - last_tick
		last_tick = now_tick
		Input.action_release(FcBindings.RELOAD)
		doing = "dead"
		var me: FcPlayer = _client.get("player")
		if me == null or not me.is_alive() or me.camera == null:
			Input.action_release(FcBindings.AIM)
			stuck_since = -1
			continue
		if hooked != me:
			hooked = me
			# The player's `used`, which the spark is drawn from (FcClient._on_local_used), not the arsenal's: that one
			# also fires on every reconciliation replay. Copied as it is emitted, so a later re-trace of a reused shot
			# cannot rewrite what this tap drew.
			me.used.connect(func(outcome: GSWeaponOutcome) -> void:
				if _shot == null and not outcome.shots.is_empty():
					_shot = _copy_shot(outcome.shots[0]))
		doing = _not_ready(me)
		if doing != "":
			continue
		doing = _clock_unsettled(g, now_tick)
		if doing != "":
			Input.action_release(FcBindings.AIM)
			continue
		var target := _pick(g, me)
		if target == null:
			doing = "no clear bot %d-%d m" % [int(NEAR_M), int(FAR_M)]
			if stuck_since < 0:
				stuck_since = now_tick
			elif now_tick - stuck_since > ceili(STUCK_SEC * float(g.get("tick_rate"))):
				stuck_since = -1
				respawns_asked += _ask_respawn()
			continue
		stuck_since = -1
		doing = "tapping"
		var row := await _tap(g, me, target, tally)
		Input.action_release(FcBindings.AIM)
		if row == "":
			continue
		print(row)
		for _f in 6:
			await get_tree().process_frame
	Input.action_release(FcBindings.AIM)
	Input.action_release(FcBindings.RELOAD)
	await _judge_open_taps(g, tally)
	print("  taps %d; aimed at the drawn torso %d; client predicted a hit %d (%d aimed); server confirmed %d of the predicted, %d of the aimed" % [
		tally["taps"], tally["aimed"], tally["predicted"], tally["aimed_predicted"], tally["predicted_confirmed"], tally["aimed_confirmed"]])
	spent[doing] = int(spent.get(doing, 0)) + _client_tick(g) - last_tick
	print("  ticks spent (of %d): %s; asked for a new spawn %d times" % [_client_tick(g) - started_tick, str(spent), respawns_asked])
	_check(_server_shot_lines > 0 or _unseen_taps == 0, "the server's shot log is readable (a shot line of the local player was found)", "%d unseen taps, no shot line" % _unseen_taps)
	_check(_unseen_taps * 4 <= int(tally["taps"]) + _unseen_taps, "at most a quarter of the taps are lost before the server resolves them", "%d lost" % _unseen_taps)
	_check(_untagged == 0, "every HIT of a scoped hitscan tap names the tick it was fired on", "%d without" % _untagged)
	_check(int(tally["taps"]) >= TAPS / 2, "the local player tapped at far drawn bots", "%d taps" % tally["taps"])
	_check(tally["predicted_confirmed"] == tally["predicted"], "every tap the client drew hitting the bot comes back a HIT",
		"%d of %d" % [tally["predicted_confirmed"], tally["predicted"]])
	_check(tally["aimed_predicted"] == tally["aimed"], "every tap aimed at the drawn torso is predicted to hit it",
		"%d of %d" % [tally["aimed_predicted"], tally["aimed"]])
	_check(tally["aimed_confirmed"] == tally["aimed"], "every tap aimed at the drawn torso is a HIT on the server",
		"%d of %d" % [tally["aimed_confirmed"], tally["aimed"]])


## Judges again the taps the server had not confirmed inside CONFIRM_SEC, once the run is over and every HIT sent has had
## time to come back. [b]A HIT naming the tap's own tick is that tap's confirmation whenever it arrives[/b]: the server tags
## each HIT with the command tick the shooter fired on ([method FcPlayerNet.shot_tick_of]), so a late one cannot be another
## tap's, and its lateness is the server's delivery (a 375 ms host hitch put taps 32-33 past the window, #13792), not its hit
## registration. A tap at a bot the server had already killed, inside [constant CORPSE_SEC] of the kill, is left out: the
## client still drew the corpse alive, and the server rightly refuses to hit a dead bot (tap 34 there).
func _judge_open_taps(g: Object, tally: Dictionary) -> void:
	if _open_taps.is_empty():
		return
	var rate := float(Engine.physics_ticks_per_second)
	var drain_until := _client_tick(g) + ceili(CONFIRM_SEC * 2.0 * rate)
	await _until(func() -> bool: return _client_tick(g) >= drain_until, CONFIRM_SEC * 40.0)
	var late := 0
	var unseen := 0
	# The server buffers its log while it runs (a shot line of tick 1012 was missing from the file at this point and
	# present once the server had quit, fc-hitreg-late 2026-12-18 PH run): stop it so it flushes, then read. Every
	# judgement below works from the recorded ticks and the file, nothing needs the live server.
	if FcSimHost.live != null:
		FcSimHost.live.call("stop")
	var server_text := FileAccess.get_file_as_string(ProjectSettings.globalize_path(FcSimHost.server_log))
	for line in server_text.split("\n"):
		_server_shot_lines += int(_is_my_shot_line(line))
	for open in _open_taps:
		var victim := int(open["victim"])
		var key := "%d:%d" % [victim, int(open["tick"])]
		if _confirmed_shots.has(key):
			late += 1
			tally["predicted_confirmed"] += int(bool(open["said_hit"]))
			tally["aimed_confirmed"] += int(bool(open["is_aimed"]))
			print("    tap %2d confirmed late: the server's HIT naming tick %d came back on client tick %d, %d ticks after the shot" % [
				int(open["n"]), int(open["tick"]), int(_hit_arrived.get(key, -1)), int(_hit_arrived.get(key, -1)) - int(open["tick"])])
			continue
		var killed_on := -1
		var kills: Array = _lethal_ticks.get(victim, [])
		for s: int in kills:
			if s < int(open["tick"]) and int(open["tick"]) - s <= ceili(CORPSE_SEC * rate):
				killed_on = s
		if not _server_saw_shot(server_text, int(open["tick"])):
			unseen += 1
			tally["predicted"] -= int(bool(open["said_hit"]))
			tally["aimed"] -= int(bool(open["is_aimed"]))
			tally["aimed_predicted"] -= int(bool(open["is_aimed"]) and bool(open["said_hit"]))
			print("    tap %2d left out: the server logged nothing for the shot of tick %d (its command never reached a tick the server resolved)" % [int(open["n"]), int(open["tick"])])
			for near in _server_shots_near(server_text, int(open["tick"]), 6):
				print("        server: %s" % near)
			continue
		if _frozen_shot(server_text, int(open["tick"])):
			tally["predicted"] -= int(bool(open["said_hit"]))
			tally["aimed"] -= int(bool(open["is_aimed"]))
			tally["aimed_predicted"] -= int(bool(open["is_aimed"]) and bool(open["said_hit"]))
			print("    tap %2d left out: the server's round had gone to its freeze (arsenals disabled) before the shot of tick %d arrived" % [int(open["n"]), int(open["tick"])])
			continue
		var died := _skipped_dead(server_text, int(open["tick"]), victim)
		if killed_on < 0 and died >= 0:
			# Killed by somebody else's shot (another bot's, or a second tap's) inside the HIT delivery window: the
			# client still draws it alive, the server rightly resolves the shot through the corpse.
			tally["predicted"] -= int(bool(open["said_hit"]))
			tally["aimed"] -= int(bool(open["is_aimed"]))
			tally["aimed_predicted"] -= int(bool(open["is_aimed"]) and bool(open["said_hit"]))
			print("    tap %2d left out: the server had bot %d dead since tick %d, before the view of the shot of tick %d (skipped as dead in its shot debug)" % [int(open["n"]), victim, died, int(open["tick"])])
			continue
		if killed_on >= 0:
			tally["predicted"] -= int(bool(open["said_hit"]))
			tally["aimed"] -= int(bool(open["is_aimed"]))
			tally["aimed_predicted"] -= int(bool(open["is_aimed"]) and bool(open["said_hit"]))
			print("    tap %2d left out: bot %d was already dead on the server, killed by the shot of tick %d" % [int(open["n"]), victim, killed_on])
	print("  %d of %d unconfirmed taps confirmed late by their own tick" % [late, _open_taps.size()])
	_unseen_taps += unseen


## Why the client's input clock is not fit for a tap yet ("" when it is): the server's reports have not taken over the lead,
## the clock is more than [constant CLOCK_LEAD_TICKS] off it, or a command reached the server late within [constant CLOCK_QUIET_SEC]
## (those are the ticks the server discards, taps included). A bounded state wait: the run's own wall and tick caps still end it.
func _clock_unsettled(g: Object, now_tick: int) -> String:
	var bridge: Object = _client.get("bridge") if _client != null else null
	var net: Object = bridge.get("net") if bridge != null else null
	var clock: Object = net.get("clock") if net != null else null
	if clock == null or not clock.has_method(&"late_lead_reports"):
		return ""
	var late := int(clock.call(&"late_lead_reports"))
	if late != _late_reports:
		_late_reports = late
		_late_report_tick = now_tick
	if not bool(clock.call(&"is_lead_reported")):
		return "input clock finding its lead"
	if absf(float(clock.call(&"lead_error"))) > CLOCK_LEAD_TICKS:
		return "input clock off its lead"
	if now_tick - _late_report_tick < ceili(CLOCK_QUIET_SEC * float(g.get("tick_rate"))):
		return "a command reached the server late"
	return ""


## Why [param me] cannot tap yet ("" when it can). An empty magazine is reloaded with the reload key, as a player does:
## a dry press only refused and started the reload after a whole track (about 330 ticks a magazine of the charge rifle).
func _not_ready(me: FcPlayer) -> String:
	var def: GSWeaponDef = me.arsenal.current_def()
	if def == null:
		return "holding nothing"
	if not def.tags.has(&"scoped"):
		return "holding %s" % def.id
	var slot: GSWeaponSlot = me.arsenal.current()
	if me.arsenal.is_reloading():
		return "reloading"
	if slot != null and def.uses_magazine() and slot.magazine_empty():
		Input.action_press(FcBindings.RELOAD)
		return "reloading"
	if not me.arsenal.is_ready():
		return "%s not ready" % def.id
	return ""


## Holds the crosshair on [param target]'s drawn torso for one frame, as a player tracks it; false once the target or the
## player is gone.
func _aim_frame(me: FcPlayer, target: FcPlayer) -> bool:
	await get_tree().process_frame
	if not is_instance_valid(target) or not target.is_alive() or not me.is_alive():
		return false
	var a := angles_to(me.camera.global_position, torso(target))
	(_client.get("_sampler") as GSFpsSampler).look_at_angles(a.x, a.y)
	return true


## Scopes in on [param target], tracks it, taps, and judges the tap against the server's answer. Returns its row, or ""
## when no shot left (the target was lost first, or the press was refused).
func _tap(g: Object, me: FcPlayer, target: FcPlayer, tally: Dictionary) -> String:
	var def: GSWeaponDef = me.arsenal.current_def()
	# Scope in and hold the crosshair on the drawn torso, frame by frame, as a player tracks it.
	Input.action_press(FcBindings.AIM)
	var drawn_prev := target.global_position
	var speed := 0.0
	for f in TRACK_FRAMES:
		if not await _aim_frame(me, target):
			return ""
		var dt := maxf(get_process_delta_time(), 0.001)
		speed = target.global_position.distance_to(drawn_prev) / dt
		drawn_prev = target.global_position
	# Wait out the bolt, still tracking, as a player does: a press inside the cooldown fired some ticks later, after
	# the frames below had checked the picture, and a tap the client drew landing read as a predicted miss (r8 taps 16, 19).
	var bolt_until := Time.get_ticks_msec() + int(CONFIRM_SEC * 20.0 * 1000.0)
	while ((me.arsenal.has_method(&"next_use_tick") and _client_tick(g) < int(me.arsenal.call(&"next_use_tick")))
			or me.spread_degrees() > STEADY_DEG) and Time.get_ticks_msec() < bolt_until:
		if not await _aim_frame(me, target):
			return ""
	_shot = null
	var victim := int(target.get("player_id"))
	var before := int(_confirmed.get(victim, 0))
	var hits_before := (_hit_ticks.get(victim, []) as Array).size()
	var range_m := me.camera.global_position.distance_to(torso(target))
	var pin := await _fire(g, me, target, def)
	# The window is CONFIRM_SEC of game time from the shot's own tick, not wall time: a slow box runs the
	# sim slower than the clock, and a wall window credited the previous tap's late HIT to the next tap.
	var deadline := (_shot.tick if _shot != null else _client_tick(g)) + ceili(CONFIRM_SEC * Engine.physics_ticks_per_second)
	await _until(func() -> bool:
		return (_shot != null and _confirmed_shots.has("%d:%d" % [victim, _shot.tick])) or _client_tick(g) >= deadline, CONFIRM_SEC * 20.0)
	var waited := _shot != null and _confirmed_shots.has("%d:%d" % [victim, _shot.tick])
	# A HIT on this bot that named another tap: the confirmation a "latest tap" match would have credited here.
	var other := not waited and int(_confirmed.get(victim, 0)) > before
	if _shot == null:
		return ""
	tally["taps"] += 1
	var miss_m := _ray_gap(_shot.origin, _shot.direction, pin["at"])
	var said_hit: bool = _sparked_on(_shot, pin["feet"]) or pin["drawn_hit"]
	var is_aimed: bool = miss_m <= AIMED_M and not pin["blocked"] and not pin["invulnerable"]
	if not waited and (said_hit or is_aimed):
		_open_taps.append({"n": tally["taps"], "victim": victim, "tick": _shot.tick, "said_hit": said_hit, "is_aimed": is_aimed})
	tally["predicted"] += int(said_hit)
	tally["predicted_confirmed"] += int(said_hit and waited)
	tally["aimed"] += int(is_aimed)
	tally["aimed_predicted"] += int(is_aimed and said_hit)
	tally["aimed_confirmed"] += int(is_aimed and waited)
	var row := "    tap %2d %-9s %5.1f m  bot %d drawn %.1f m/s  ray %.3f m off the torso  crosshair %.3f deg %.2f m off the shot  client %-4s server %s  tick %d feet %s dir %s" % [
		tally["taps"], def.id, range_m, victim, speed, miss_m, pin["cam_deg"], pin["eye_gap"], "HIT" if said_hit else "miss",
		"HIT" if waited else ("other-tap" if other else "nothing"), _shot.tick, (pin["feet"] as Vector3).snappedf(0.001),
		_shot.direction.normalized().snappedf(0.00001)]
	row += "  drawn_crouch %.3f" % float(pin["crouch"])
	if pin.has("sent"):
		row += "  (sent: %s)" % pin["sent"]
	if not waited:
		# Beside the server's origin and impacts: a pellet the server spread the client did not (or an eye it put elsewhere).
		row += "  (origin %s impacts %s spread %.3f)" % [str(_shot.origin.snappedf(0.001)), str(_shot.impacts.slice(0, 2)), float(pin.get("spread", -1.0))]
	if pin["blocked"]:
		row += "  (line to the torso blocked as it left)"
	if pin["invulnerable"]:
		row += "  (spawn-protected as it left)"
	if pin["drawn_why"] != "" and (is_aimed or waited):
		row += "  (drawn: %s)" % pin["drawn_why"]
	if other:
		row += "  (server named tick %s)" % str((_hit_ticks.get(victim, []) as Array).slice(hits_before))
	return row


## Presses fire on the tracked [param target] (held to a full charge for a charged rifle) and pins what the client drew
## on the frame the shot left: the target's torso and feet, whether the drawn body was hit, blocked or spawn-protected.
func _fire(g: Object, me: FcPlayer, target: FcPlayer, def: GSWeaponDef) -> Dictionary:
	var pin := {"at": torso(target), "feet": target.global_position, "cam_deg": 0.0, "eye_gap": 0.0, "drawn_hit": false,
		"drawn_why": "", "blocked": false, "invulnerable": false, "crouch": target.controller.state.crouch_fraction}
	var pinned := false
	Input.action_press(FcBindings.FIRE)
	if me.arsenal.fire_mode() == GSWeaponDef.Fire.CHARGE:
		# A charged rifle (the snipers pool's rail rifle) fires on release, and refuses one released under its
		# minimum: a one-frame tap never left the barrel. Held to a full charge on the tracked torso, as a player does.
		var pressed_at := _client_tick(g)
		var full := int(me.arsenal.ticks_for(def, def.charge_ticks)) + 2
		var hold_until := Time.get_ticks_msec() + int(CONFIRM_SEC * 20.0 * 1000.0)
		while _client_tick(g) - pressed_at < full and me.is_alive() and Time.get_ticks_msec() < hold_until:
			await _aim_frame(me, target)
		Input.action_release(FcBindings.FIRE)
	# At least three frames, and on until the shot leaves (a slow box simulates several ticks a frame, and the shot
	# can leave after the third), so the picture is always checked on the frame the shot is drawn.
	var pressed_tick := _client_tick(g)
	var shot_wait := ceili(CONFIRM_SEC * Engine.physics_ticks_per_second)
	var held_frames := 0
	var held_until := Time.get_ticks_msec() + int(CONFIRM_SEC * 20.0 * 1000.0)
	while held_frames < 3 or (_shot == null and _client_tick(g) - pressed_tick < shot_wait and me.is_alive()
			and Time.get_ticks_msec() < held_until):
		held_frames += 1
		await _aim_frame(me, target)
		if _shot == null or pinned:
			continue
		pinned = true
		# The crosshair is the camera's forward; the shot should leave along it from the eye.
		pin["cam_deg"] = rad_to_deg((-me.camera.global_basis.z).angle_to(_shot.direction.normalized()))
		pin["eye_gap"] = me.camera.global_position.distance_to(_shot.origin)
		pin["spread"] = me.spread_degrees()
		if not is_instance_valid(target):
			continue
		pin["at"] = torso(target)
		pin["feet"] = target.global_position
		pin["crouch"] = target.controller.state.crouch_fraction
		# What the command told the server it drew: its view tick and each target's own pair and resume ease (mm),
		# to set beside the server's eased feet when a fast-drawn bot's tap comes back a miss.
		var bridge: Object = _client.get("bridge") if _client != null else null
		if bridge != null:
			pin["sent"] = "render %s targets %s" % [str(bridge.get("_shot_render_for")), str(bridge.get("_targets_for"))]
		pin["drawn_hit"] = _drawn_on(me, _shot, target)
		# Protected as the shot left (a bot respawned while tracked): the client draws no flesh on it and
		# the server lands "invulnerable", both by design (dedicated r1 taps 12, 16, 20, 24, 29).
		pin["invulnerable"] = target.invulnerable_view
		# The line is judged again as the shot leaves: a bot that stepped behind a corner or into the
		# shooter while tracked is the shooter's miss on both ends, not a lost shot.
		var combat: GSCombatManager = g.get("combat")
		pin["blocked"] = combat != null and (not _clear(combat, combat.hitbox_sets(), _shot.origin, target)
			or _world_first(combat, _shot, pin["at"]) or _stacked(g, me, target))
		if not pin["drawn_hit"]:
			pin["drawn_why"] = _drawn_detail(me, _shot, target)
	Input.action_release(FcBindings.FIRE)
	return pin


## The live bot nearest the middle of the band whose drawn hitboxes are the first thing the combat trace
## meets on the line from the eye to its drawn torso, or null.
func _pick(g: Object, me: FcPlayer) -> FcPlayer:
	var eye := me.camera.global_position
	var combat: GSCombatManager = g.get("combat")
	if combat == null or combat.trace == null:
		return null
	combat.trace.exclude = [me.hitboxes] if me.hitboxes != null else []
	var sets := combat.hitbox_sets()
	var best: FcPlayer = null
	var best_d := INF
	for p: FcPlayer in g.call("players"):
		# A spawn-protected bot takes no hit by design: the server answers "invulnerable", not HIT. Read from
		# `invulnerable_view`, not the bubble's `protected_view`: the bubble is only drawn while it is wanted.
		if p == me or not p.is_alive() or p.protected_view or p.invulnerable_view:
			continue
		var d := eye.distance_to(torso(p))
		if d < NEAR_M or d > FAR_M or not _clear(combat, sets, eye, p):
			continue
		var score := absf(d - 0.5 * (NEAR_M + FAR_M))
		if score < best_d:
			best_d = score
			best = p
	return best


## Whether another live body stands within a body's width of [param target]: respawned bots can land on one spot, and a
## ray through both bodies is drawn on one and judged on the other, which is neither end's lost shot.
static func _stacked(g: Object, me: FcPlayer, target: FcPlayer) -> bool:
	for p: FcPlayer in g.call("players"):
		if p != me and p != target and p.is_alive() \
				and Vector2(p.global_position.x - target.global_position.x, p.global_position.z - target.global_position.z).length() < BODY_RADIUS_M:
			return true
	return false


## Whether the server's log has any record (resolved or refused) of the local player's shot of [param tick]. A shot that
## left no record never reached a tick the server resolved: an overloaded host drops late commands, which no client can
## tell from the drawn shot, so such a tap is left out and counted (bounded by a check) instead of judged.
func _server_saw_shot(text: String, tick: int) -> bool:
	for line in text.split("\n"):
		if _is_my_shot_line(line):
			# One tick either side: a press the server's cooldown buffer released a tick before the client's own did
			# is the same tap (fc-hitreg-late 2026-12-18, tap 10: refused at 1728, traced at 1731, drawn at 1732).
			var at := _line_tick(line)
			if at >= 0 and absi(at - tick) <= 1:
				return true
		elif line.contains("shot debug fire refused by=1 ") and line.contains("tick=%d " % tick):
			return true
	return false


## Whether [param line] is the server's "shot debug" line for a shot of the local player (id 1). The fields are logged
## in key order (`ahead` first), so "shot debug by=1" never matched: every tap counted as unseen unless the server had
## also logged a refusal on it, which is what made the hosted run "lose" 6 to 21 taps a run (fc-hitreg-late 2026-12-18).
static func _is_my_shot_line(line: String) -> bool:
	return line.contains("shot debug") and line.contains(" by=1 ") and not line.contains("fire refused") \
		and not line.contains("input overflow")


## The server tick a "shot debug" line was logged on, -1 without one.
static func _line_tick(line: String) -> int:
	var at := line.find(" tick=")
	return line.substr(at + 6).to_int() if at >= 0 else -1


## The server's own lines about the local player's shots within [param span] ticks of [param tick], for a tap it has no record of.
func _server_shots_near(text: String, tick: int, span: int) -> PackedStringArray:
	var out := PackedStringArray()
	for line in text.split("\n"):
		if not (_is_my_shot_line(line) or line.contains("shot debug fire refused by=1 ") or line.contains("input overflow")):
			continue
		var at := line.find("tick=")
		if at >= 0 and absi(line.substr(at + 5).to_int() - tick) <= span:
			out.append(line.substr(0, 160))
	return out


## The server tick [param victim] died at when the server's shot debug for the player's shot of [param tick] lists it among
## the bots it skipped as dead before the shot's view (its rewind traces a death after the view), else -1.
func _skipped_dead(text: String, tick: int, victim: int) -> int:
	var key := "tick=%d " % tick
	var dead := "%d: \\\"dead since " % victim
	for line in text.split("\n"):
		var at := line.find(dead)
		if at >= 0 and _is_my_shot_line(line) and line.contains(key):
			# Only the digits: String.to_int() would run on into the next entry's id after the closing quote.
			return line.substr(at + dead.length()).get_slice("\\", 0).to_int()
	return -1


## Whether the server refused the player's shot of [param tick] because the round's freeze had disabled the arsenals: the
## client learns of the countdown later than the server entered it, so a tap in that gap is drawn and never judged.
func _frozen_shot(text: String, tick: int) -> bool:
	for line in text.split("\n"):
		if line.contains("tick=%d " % tick) and line.contains("The arsenal is disabled.") and not line.contains("lag=-1.0"):
			return true
	return false


## Whether the first thing on the line from [param eye] to [param p]'s drawn torso, world or body, is that bot's own
## hitboxes: a wall or another bot in front is the shooter's miss, not a lost shot.
static func _clear(combat: GSCombatManager, sets: Array[GSHitboxSet], eye: Vector3, p: FcPlayer) -> bool:
	var to := torso(p)
	var hit := combat.trace.ray(eye, (to - eye).normalized(), eye.distance_to(to) + 1.0, sets)
	return hit.ok() and hit.hitbox != null and p.hitboxes != null and p.hitboxes.is_ancestor_of(hit.hitbox)


## Whether [param shot]'s own ray meets the world short of [param at]: the scope's sway leaves a shot up to a few tenths
## of a degree off the crosshair, and r8's tap 22 grazed a crate top 24 m out that the line to the torso cleared. Both
## ends traced that crate, so it is the shooter's miss, not a lost shot.
static func _world_first(combat: GSCombatManager, shot: GSShot, at: Vector3) -> bool:
	var dir := shot.direction.normalized()
	var along := (at - shot.origin).dot(dir)
	var hit := combat.trace.ray(shot.origin, dir, along)
	return hit.ok() and hit.blocked and hit.distance < along - BODY_RADIUS_M


## Whether one of [param shot]'s predicted impacts is on the drawn body standing at [param feet].
static func _sparked_on(shot: GSShot, feet: Vector3) -> bool:
	for at in shot.impacts:
		var flat := Vector2(at.x - feet.x, at.z - feet.z)
		if flat.length() <= BODY_RADIUS_M and at.y >= feet.y - 0.1 and at.y <= feet.y + BODY_TOP_M:
			return true
	return false


## Whether the client's own shot picture lands on [param target]: AwShotFx's ray (from the shot's eye, its mask, its
## carrier excluded; from fc-weapons 51 refined to the hit zones) striking the target's body, drawn as a flesh impact.
static func _drawn_on(me: FcPlayer, shot: GSShot, target: FcPlayer) -> bool:
	if not is_instance_valid(target) or me.weapons == null or not me.weapons.has_method(&"shot_fx"):
		return false
	var fx: AwShotFx = me.weapons.call(&"shot_fx")
	if fx == null or fx.get_world_3d() == null:
		return false
	var dir := shot.direction.normalized()
	var found: Dictionary
	if fx.has_method(&"trace_ray"):
		# fc-weapons 51: the ray the spark is really drawn from, which asks the body's hit zones past its capsule.
		found = fx.call(&"trace_ray", shot.origin, dir, 400.0)
	else:
		var query := PhysicsRayQueryParameters3D.create(shot.origin, shot.origin + dir * 400.0, fx.collision_mask, fx.exclude)
		found = fx.get_world_3d().direct_space_state.intersect_ray(query)
	var node := found.get("collider") as Node
	return node != null and (node == target or target.is_ancestor_of(node))


## What the drawn picture met instead of [param target], for a tap the client drew missing: the shot effect's ray,
## the target's own hit zones on the same line, and where those zones stand.
static func _drawn_detail(me: FcPlayer, shot: GSShot, target: FcPlayer) -> String:
	if not is_instance_valid(target) or me.weapons == null or not me.weapons.has_method(&"shot_fx"):
		return "no shot effects"
	var fx: AwShotFx = me.weapons.call(&"shot_fx")
	if fx == null or fx.get_world_3d() == null:
		return "no shot effects"
	var dir := shot.direction.normalized()
	var found: Dictionary = fx.call(&"trace_ray", shot.origin, dir, 400.0) if fx.has_method(&"trace_ray") else {}
	var node := found.get("collider") as Node
	var met := "nothing" if node == null else "%s %s at %s" % [node.get_class(), node.name, str((found.get("position", Vector3.ZERO) as Vector3).snappedf(0.001))]
	var zones := "no zones"
	if target.hitboxes != null:
		var on := target.hitboxes.intersect_ray(shot.origin, dir, 400.0)
		zones = "zones %s%s" % ["enabled" if target.hitboxes.enabled else "DISABLED", (" hit %s" % str(on.point.snappedf(0.001))) if on.ok() else " missed"]
		for box in target.hitboxes.hitboxes():
			zones += " %s@%s r%.3f h%.3f" % [box.name, str(box.global_position.snappedf(0.001)), box.radius, box.height]
	return "met %s; %s; invulnerable_view %s" % [met, zones, str(target.invulnerable_view)]


## What a tap needs of [param shot], taken when it is drawn.
static func _copy_shot(shot: GSShot) -> GSShot:
	var copy := GSShot.new()
	copy.origin = shot.origin
	copy.direction = shot.direction
	copy.tick = shot.tick
	copy.impacts = shot.impacts.duplicate()
	return copy


## How far the ray from [param origin] along [param direction] passes from [param at].
static func _ray_gap(origin: Vector3, direction: Vector3, at: Vector3) -> float:
	var dir := direction.normalized()
	var along := maxf(0.0, (at - origin).dot(dir))
	return (origin + dir * along).distance_to(at)


func _print_server_lines() -> void:
	var text := FileAccess.get_file_as_string(ProjectSettings.globalize_path(FcSimHost.server_log))
	var shown := 0
	for line in text.split("\n"):
		if line.contains("shot debug"):
			print("  [server] ", line.left(420))
		elif shown < 30 and (line.contains("rewind") or line.contains("refus") or line.contains("overrun") or line.contains("ERROR")
				or line.contains("WARNING") or line.contains("at: ")):
			shown += 1
			print("  [server] ", line.left(300))
	print("  [server] log: %d bytes, %d rewind/refusal lines" % [text.length(), shown])


## Builds [member _client]: here the solo client, which starts the hosted server process itself and joins it over its
## local link. False when nothing could be built.
func _start_client() -> bool:
	FcSimHost.forced = 1
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("offline_bots", BOTS)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	return true


func _end() -> void:
	Input.action_release(FcBindings.AIM)
	Input.action_release(FcBindings.FIRE)
	FcSimHost.forced = -1
	FcSimHost.ask_map = ""
	FcSimHost.ask_mode = ""
	FcSimHost.ask_cvars = PackedStringArray()
	if _client != null:
		_client.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
	print("%s: %d checks, %d failed" % [_suite(), _checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)
