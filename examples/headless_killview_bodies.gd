extends GSGameCheckSuite

const FcContent := preload("../game/fc_content.gd")
const KillPov := preload("../game/fc_kill_pov.gd")
const CharApi := preload("res://addons/gs_player_char/gs_player_char_api.gd")
const BOTS := 12
const EXPECTED_CHECKS := 9
## Aux column 0 of a state row: the weapon carried then.
const ROW_WEAPON := 5
const ROW_SPEED := 16
## Metres a second from which a body counts as running.
const RUN_SPEED := 2.0
## The ways the player tries to run, in turn.
const WAYS: Array[StringName] = [&"gs_fps_forward", &"gs_fps_right", &"gs_fps_back", &"gs_fps_left"]
## Metres over the head bone (the base of the skull) a muzzle or both hands may reach: past this the gun points at the sky.
const OVER_HEAD := 0.35
## Metres between the hands past which a long gun is not held in both.
const APART := 0.55
## Degrees the face may look over the aim before it is tallied.
const GAZE_OVER := 20.0
## The gs_player_char level that solves the hold of a body recorded off camera.
const HOLD_LEVEL := 160
## The counters a kind of body starts with.
const NONE_SEEN := {"frames": 0, "ran": 0, "no_gun": 0, "other_gun": 0, "gun_up": 0, "hands_up": 0, "apart": 0, "muzzle_max": -9.0, "hands_max": -9.0}

## A body the kill view replays is a person carrying the recorded gun: the local player runs, dies, and every body the
## replay draws alive must show that gun, whole, in front of the chest.
var _client: Node = null
var _host: Node = null
var _game: Object = null
var _me: Object = null
var _watching := false
var _seen := {"me": NONE_SEEN.duplicate(), "bot": NONE_SEEN.duplicate(), "live": NONE_SEEN.duplicate()}
## Frames per reason ("who gun up clip|overlay|state"), printed for diagnosis.
var _why: Dictionary[Array, int] = {}
var _what := {}
var _killer: Object = null
var _kills := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	process_priority = 1 << 29
	_run.call_deferred()


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _until(cond: Callable, limit: float) -> bool:
	var end := Time.get_ticks_msec() + int(limit * 1000.0)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await _wait(0.05)
	return cond.call()


func _process(_delta: float) -> void:
	if _client != null and _game != null and _me != null and not _watching and _me.is_alive():
		_live()
	if not _watching or _host == null:
		return
	var again: Array = _host.get(&"_again")
	if again.size() != 3:
		return
	var s: Dictionary = again[0]
	var late: bool = float(s["alpha"]) >= 0.5
	var rows: Dictionary = s["b"]
	var olds: Dictionary = s["a"]
	for id: Variant in rows:
		var row: Array = rows[id] if late else olds.get(id, rows[id])
		var p: Node = _game.player_for(int(id))
		if p == null or not bool(row[3]):
			continue
		var body: Node3D = p.get(&"body_mesh")
		if body == null or not body.is_visible_in_tree():
			continue
		_note("me" if p == _me else "bot", p, KillPov.weapon_of(float(row[ROW_WEAPON])), float(row[ROW_SPEED]), float(row[2]))


## The same measure on every bot's live drawn body.
func _live() -> void:
	for id: Variant in _client.get("_bots"):
		var p: Node = _client.get("_bots")[id]
		var body: Node3D = p.get(&"body_mesh")
		if body != null and body.is_visible_in_tree() and bool(p.call(&"is_alive")):
			_note("live", p, (p.get(&"held") as Node).call(&"equipped"), Vector3(p.get(&"controller").state.velocity).length(), 0.0)


func _tally(why: Array) -> void:
	_why[why] = int(_why.get(why, 0)) + 1


## One drawn body, for a render tool built on this check (tools/render_killview_bodies.gd).
func _drawn(_who: String, _p: Node, _what: Dictionary) -> void:
	pass


## Counts one drawn body: the gun is there, is [param want], and its muzzle is no higher over the head than a level hold puts it.
func _note(who: String, p: Node, want: StringName, speed: float, pitch: float) -> void:
	var n: Dictionary = _seen[who]
	var held: Node3D = p.get(&"held")
	var figure: Node3D = p.get(&"figure")
	var sk: Skeleton3D = figure.call(&"skeleton")
	var y := func(bone: String) -> float: return (sk.global_transform * sk.get_bone_global_pose(sk.find_bone(bone))).origin.y
	var feet: float = minf(y.call("Foot.L"), y.call("Foot.R"))
	var head: float = y.call("Head") - feet
	_what.clear()
	_what["head"] = head
	_what["left"] = y.call("Middle1.L") - feet
	_what["right"] = y.call("Middle1.R") - feet
	_what["speed"] = speed
	_what["pitch"] = pitch
	_what["aim"] = rad_to_deg(figure.get(&"aim_pitch"))
	_what["clip"] = figure.get(&"clip")
	_what["overlay"] = figure.get(&"overlay")
	_what["state"] = figure.get(&"state")
	_what["gun"] = want
	n["frames"] += 1
	n["ran"] += int(speed > RUN_SPEED)
	if held == null or not held.is_visible_in_tree():
		n["no_gun"] += 1
	else:
		n["other_gun"] += int(held.call(&"equipped") != want)
		if want != &"":
			var muzzle: Transform3D = held.call(&"muzzle_transform")
			var up: float = muzzle.origin.y - feet - head
			_what["barrel"] = rad_to_deg(asin(clampf(-muzzle.basis.orthonormalized().z.y, -1.0, 1.0)))
			_what["muzzle"] = up + head
			n["gun_up"] += int(up > OVER_HEAD)
			n["muzzle_max"] = maxf(n["muzzle_max"], up)
	var hands := minf(_what["left"], _what["right"]) - head
	n["hands_up"] += int(hands > OVER_HEAD)
	n["hands_max"] = maxf(n["hands_max"], hands)
	var grip := func(bone: String) -> Vector3: return sk.get_bone_global_pose(sk.find_bone(bone)).origin
	var wide: bool = (sk.global_transform.basis * (grip.call("Middle1.L") - grip.call("Middle1.R"))).length() > APART
	_what["apart"] = wide
	n["apart"] += int(wide)
	if _what.get("muzzle", 0.0) - head > OVER_HEAD:
		_tally([who, "gun up", _what["clip"], _what["state"], snappedi(int(_what["aim"]), 15), snappedi(int(_what["barrel"]), 15)])
	# How far the face looks over where the body aims: the head bone's turn from rest, on the figure's forward.
	var bone := sk.find_bone("Head")
	var turn := sk.get_bone_global_pose(bone).basis.orthonormalized() * sk.get_bone_global_rest(bone).basis.orthonormalized().inverse()
	var ahead := (sk.global_transform.basis.inverse() * -figure.global_transform.basis.z).normalized()
	var gaze := (sk.global_transform.basis * (turn * ahead)).normalized()
	_what["gaze_over"] = rad_to_deg(asin(clampf(gaze.y, -1.0, 1.0))) - _what["aim"]
	if _what["gaze_over"] > GAZE_OVER:
		_tally([who, "gaze up", _what["clip"], _what["overlay"], _what["state"]])
	_drawn(who, p, _what)


func _run() -> void:
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("offline_bots", BOTS)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	while _game == null or _game.match_node == null:
		await _wait(0.1)
		_game = _client.get("game")
	var rules: Object = _game.match_node.rules
	rules.warmup_sec = 0.0
	rules.countdown_sec = 0.0
	rules.min_players = 1
	rules.score_limit = 100000
	rules.time_limit_sec = 0.0
	var live := await _until(func() -> bool:
		_me = _client.get("player")
		return _me != null and _me.is_alive() and _game.match_node.state == GSMatch.State.LIVE, 120.0)
	if not _check(live, "the offline match goes live"):
		_report(EXPECTED_CHECKS)
		return
	_host = _client.get("killcam")
	for k in 2:
		await _kill(k)
	print("SEEN ", JSON.stringify(_seen))
	print("WHY ", _why)
	var me: Dictionary = _seen.get("me", {"frames": 0, "ran": 0, "no_gun": 1, "other_gun": 1, "gun_up": 1, "hands_up": 1})
	var bot: Dictionary = _seen.get("bot", {"frames": 0, "no_gun": 1, "gun_up": 1})
	_check(me["frames"] >= 60 and me["ran"] * 8 >= me["frames"], "the replay draws the victim running (%d frames, %d running)" % [me["frames"], me["ran"]])
	_check(me["no_gun"] == 0, "the replayed victim holds a gun (%d frames without)" % me["no_gun"])
	_check(me["other_gun"] == 0, "it is the gun carried then (%d frames of another)" % me["other_gun"])
	_check(me["gun_up"] == 0 and me["hands_up"] == 0, "the gun stays at the chest (%d frames of muzzle, %d of hands over the head)" % [me["gun_up"], me["hands_up"]])
	_check(bot["frames"] >= 60 and bot["no_gun"] * 50 <= bot["frames"], "the replayed bots hold guns (%d of %d frames without)" % [bot["no_gun"], bot["frames"]])
	var solved: bool = CharApi.LEVEL >= HOLD_LEVEL
	if solved:
		_check(me["apart"] * 10 <= me["frames"], "you have both hands on the gun (%d of %d frames apart)" % [me["apart"], me["frames"]])
		_check(bot["apart"] * 4 <= bot["frames"], "the replayed bots have both hands on the gun (%d of %d frames apart)" % [bot["apart"], bot["frames"]])
	var kept := 0
	for p: Node in (_client.get("_bots") as Dictionary).values() + [_me]:
		kept += int(p.get(&"replaying_gun") == true)
	_check(kept == 0, "every gun is the live state's again after the replay (%d are not)" % kept)
	_report(EXPECTED_CHECKS + 2 * int(solved))


func _kill(k: int) -> void:
	var view: Node = _client.get("killview")
	# A bot may get the player first, and that kill view is half over by the time it is watched: run again until ours is the kill.
	for go in 8:
		await _until(func() -> bool: return _me.is_alive() and not view.is_active(), 30.0)
		# The next way each time, so a wall in front does not leave the player standing.
		for a in WAYS:
			Input.action_release(a)
		Input.action_press(WAYS[(k + go) % WAYS.size()])
		# Too much health for the bots to get the player before the run is on record.
		_me.get(&"health").health = 100000.0
		await _wait(3.0)
		if _me.is_alive() and Vector3(_me.get(&"controller").state.velocity).length() > RUN_SPEED:
			break
	_me.get(&"health").health = minf(_me.get(&"health").health, _me.get(&"health").max_health)
	var bots: Dictionary = _client.get("_bots")
	var killer: Object = bots.values()[k]
	for i in 60:
		for b: Object in bots.values():
			if b.is_alive():
				killer = b
		if not _me.is_alive():
			break
		var damage := GSDamage.make(killer.player_id, _me.player_id, 1000.0, _game.combat.damage_type(FcContent.DAMAGE_BULLET))
		damage.weapon_id = &"smg"
		damage.tick = _game.current_tick()
		_game.combat.apply_damage(damage)
		await _wait(0.2)
	for a in WAYS:
		Input.action_release(a)
	var kv: Node = _client.get("killview")
	if not _check(await _until(func() -> bool: return kv.is_active(), 20.0), "kill %d: the kill view plays" % k):
		return
	for p: Node in (_client.get("_bots") as Dictionary).values() + [_me]:
		(_host.get(&"always_posed") as Dictionary)[p.get(&"player_id")] = true
	_killer = killer
	_kills = k
	_watching = true
	while kv.is_active():
		await get_tree().process_frame
	_watching = false
