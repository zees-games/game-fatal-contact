extends GSGameCheckSuite

const FcNameplateView := preload("../game/fc_nameplate_view.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const TagRules := preload("../game/fc_name_tag_rules.gd")

## Bots in the offline match: enough that the remote LOD thins some and every stage sees a crowd.
const BOTS := 31
## Seconds each phase plays.
const PLAY_SEC := 6.0
## Comparisons each stage needs in a native phase before it is judged: a phase that saw fewer (the camera player killed
## after all, so the death replay hid every tag: r_tag 0/0) plays on, up to [constant EXTRA_SEC] more, instead of failing on no sample.
const MIN_SAMPLES := 20
const EXTRA_SEC := 12.0
## Each stage and the GSSimRemoteRender method it needs. A library without it FAILS the suite: the script alone would compare nothing.
const STAGE_METHODS := {&"r_held": &"", &"r_tag": &"", &"r_anim": &"", &"r_gate": &"gate", &"r_pose": &"pose", &"r_rest": &"rest"}

## Settled name tags (cl_native_r_tag_steady), compared in phases of their own: while they are left to gs-sim, r_tag has few tags to compare.
const STEADY := &"r_tag_steady"
## Metres over which the second settled phase fades tags out, short enough that a crowd stands on both sides and inside it.
const STEADY_FADE := Vector2(5.0, 45.0)

## gs-sim's remote render stages (cl_native_r_held, r_tag, r_anim, r_gate, r_pose, r_due) against the script: render parity works out both answers
## every frame per remote player and counts differences. Phases: native, all three off (the script alone, comparing
## nothing), native again (the gates start from what the script told).
var _client: Node = null
var _game: Object = null
var _stages_run: Array[StringName] = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	# A mismatch prints which body and both answers.
	GSLog.set_channel_level(FcNameplateView.RENDER_PARITY_CHANNEL, GSLog.Level.WARN)
	_run.call_deferred()


## The stages this gs-sim library has.
func _stages() -> Array[StringName]:
	var out: Array[StringName] = []
	for s: StringName in STAGE_METHODS:
		var method: StringName = STAGE_METHODS[s]
		if method == &"" or ClassDB.class_has_method(&"GSSimRemoteRender", method):  # perf-lint: allow dynamic_call test probe
			out.append(s)
		else:
			_check(false, "the loaded gs-sim library has GSSimRemoteRender.%s (else %s is not compared)" % [method, s])
	return out


func _wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _until(cond: Callable, limit: float) -> bool:
	var t := 0.0
	while t < limit:
		if cond.call():
			return true
		await _wait(0.05)
		t += 0.05
	return cond.call()


func _set_native(on: bool) -> void:
	FcNameplateView.native_r_held = on
	FcNameplateView.native_r_tag = on
	FcNameplateView.native_r_anim = on
	FcNameplateView.native_r_gate = on
	FcNameplateView.native_r_pose = on
	FcNameplateView.native_r_due = on


## The camera player made invulnerable again: a respawn (or a round) gives it a fresh health.
func _keep_me_alive() -> void:
	var me_now: Object = _client.get("player")
	if me_now != null and me_now.get("health") != null:
		(me_now.get("health") as Object).set("invulnerable", true)


## One native phase: [constant PLAY_SEC], then on until every stage compared [constant MIN_SAMPLES] or [constant EXTRA_SEC] ran out.
func _play_native() -> void:
	_keep_me_alive()
	FcNameplateView.reset_render_parity()
	await _wait(PLAY_SEC)
	var extra := 0.0
	while extra < EXTRA_SEC and _fewest_compared() < MIN_SAMPLES:
		_keep_me_alive()
		await _wait(0.5)
		extra += 0.5
	if extra > 0.0:
		print("  played %.1f s more for samples: %s" % [extra, _counts()])


## Settled tags left to gs-sim and compared with the script's answer: at full strength, then fading with distance.
func _play_steady() -> void:
	if not ClassDB.class_has_method(&"GSSimRemoteRender", &"step_tags"):  # perf-lint: allow dynamic_call test probe
		_check(false, "the loaded gs-sim library has GSSimRemoteRender.step_tags (else settled tags are not compared)")
		return
	var stages := _stages_run
	var fade := Vector2(TagRules.fade_start, TagRules.fade_end)
	_stages_run = [STEADY]
	FcNameplateView.native_tag_steady = true
	FcNameplateView.render_parity_steady = true
	for fading: bool in [false, true]:
		TagRules.fade_start = STEADY_FADE.x if fading else fade.x
		TagRules.fade_end = STEADY_FADE.y if fading else 0.0
		await _play_native()
		_check(FcNameplateView.render_parity_compared[STEADY] > 0 and FcNameplateView.render_parity_mismatches[STEADY] == 0
				and FcNameplateView.render_parity_mismatches[&"r_tag"] == 0,
			"settled tags%s: gs-sim's size, fade and place match the script" % (", fading with distance" if fading else ""), _counts())
	FcNameplateView.render_parity_steady = false
	TagRules.fade_start = fade.x
	TagRules.fade_end = fade.y
	_stages_run = stages


func _fewest_compared() -> int:
	var low := 1 << 30
	for s: StringName in _stages_run:
		low = mini(low, int(FcNameplateView.render_parity_compared[s]))
	return low


func _counts() -> String:
	var parts := PackedStringArray()
	for s: StringName in _stages_run:
		parts.append("%s %d/%d" % [s, FcNameplateView.render_parity_mismatches[s], FcNameplateView.render_parity_compared[s]])
	return ", ".join(parts)


func _run() -> void:
	if not GSSim.has(&"remote_render"):
		_check(false, "the loaded gs-sim library has GSSimRemoteRender")
		_report()
		return
	_stages_run = _stages()
	# cl_native_r_due: the due lists are what the r_rest stage compares.
	_check(FcNameplateView._render_due_ready(), "cl_native_r_due: the render stages answer due lists (GSSimRemoteRender.rest)")
	var _scratch := FcPresentation.use_scratch_settings("headless_render_parity")
	# Every enemy's tag drawn steadily, so the tag stage has bodies to place.
	TagRules.client_names = TagRules.ALL
	TagRules.client_bars = TagRules.ALL
	TagRules.enemy_bar_mode = 2
	TagRules.enemy_name_mode = 2
	# Not faded out with distance either: with every enemy past fade_end (60 m) for a whole stage, no tag was placed
	# and the stage compared nothing (r_tag 0/0). Deaths still hide and show tags again, as the fade did.
	TagRules.fade_end = 0.0
	_set_native(true)
	FcNameplateView.render_parity = true
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("offline_bots", BOTS)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	while _game == null or _game.match_node == null:
		await _wait(0.1)
		_game = _client.get("game")
	_game.match_node.rules.warmup_sec = 0.0
	_game.match_node.rules.countdown_sec = 0.0
	_game.match_node.rules.min_players = 1
	_game.match_node.rules.score_limit = 100000
	_game.match_node.rules.time_limit_sec = 0.0
	var live := await _until(func() -> bool:
		var me: Object = _client.get("player")
		return me != null and me.is_alive() and _game.match_node.state == GSMatch.State.LIVE, 120.0)
	if not _check(live, "the offline match goes live"):
		_report()
		return
	# Kept alive: once the bots kill it, the death replay's camera hides every live tag (FcKillPov) for the rest of
	# the stage, and the third stage compared no tag at all (r_tag 0/0) while r_held and r_anim, which need no camera,
	# still did.
	_keep_me_alive()
	# Long enough for the bots to spread out, run and fight.
	await _wait(2.0)

	await _play_native()
	for s: StringName in _stages_run:
		_check(FcNameplateView.render_parity_compared[s] > 0 and FcNameplateView.render_parity_mismatches[s] == 0,
			"native: every remote player's %s matches the script" % s, _counts())

	_set_native(false)
	FcNameplateView.reset_render_parity()
	await _wait(PLAY_SEC)
	var compared := 0
	for s: StringName in _stages_run:
		compared += FcNameplateView.render_parity_compared[s]
	_check(compared == 0, "cvars off: the script path runs alone", _counts())

	_set_native(true)
	await _play_native()
	for s: StringName in _stages_run:
		_check(FcNameplateView.render_parity_compared[s] > 0 and FcNameplateView.render_parity_mismatches[s] == 0,
			"native again after the script: every remote player's %s matches" % s, _counts())
	await _play_steady()
	# cl_remote_pipeline_native 0: every stage stays in script whatever the per-stage cvars say.
	FcNameplateView.remote_pipeline_native = false
	FcNameplateView.reset_render_parity()
	await _wait(PLAY_SEC)
	compared = 0
	for s: StringName in _stages_run:
		compared += FcNameplateView.render_parity_compared[s]
	_check(compared == 0, "cl_remote_pipeline_native 0: the script path runs alone", _counts())
	FcNameplateView.remote_pipeline_native = true
	FcNameplateView.render_parity = false
	_report()
