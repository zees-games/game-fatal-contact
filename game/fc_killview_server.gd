extends GSKillViewServer

## The kill view's server over FC: [method record] hands each living player's eye straight to [method GSKillViewRing.record], aux
## floats in one reused buffer, and builds an eye only when [method GSKillViewRing.is_due] takes it. [member eyes_fn] still lists the
## eyes as dictionaries, for a probe or a test.

const KillPov := preload("fc_kill_pov.gd")
const FcPlayer := preload("fc_player.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcKillViewNative := preload("fc_killview_native.gd")
const FcSpectate := preload("fc_spectate.gd")

## Off builds every living eye and lets the ring refuse the ones it does not keep, as before:
## headless_bot_pull holds the two to the same samples.
static var ask_due_only := true

## Whether [method record_tick] spreads the players over the ticks between two rows. Off records them all on the same tick.
static var stagger := true

## The FC game whose players are the eyes. A Node, so holding it makes no reference cycle.
var game: Node = null

## Ticks between two rows of one player, and this tick's turn among them. 1 and 0 outside a staggered [method record_tick]: everybody.
var _turns := 1
var _turn := 0

var _native := FcKillViewNative.new()
## The players of one [method record] the script builds.
var _script_eyes: Array[FcPlayer] = []


func _init(p_rules: GSKillViewRules = null, p_game: Node = null) -> void:
	super(p_rules)
	game = p_game
	# A bound method holds no strong reference to this server: no cycle.
	eyes_fn = _eyes


## Drops the clip of a victim already back on a chosen respawn time: the client would hold it and play it on the next death.
func collect(time: float, tick: int) -> Array[Dictionary]:
	var out := super(time, tick)
	if out.is_empty() or game == null:
		return out
	return out.filter(func(c: Dictionary) -> bool:  # perf-lint: allow all only on a tick a clip is ready
		var p: FcPlayer = game.call(&"player_for", int(c["victim"]))  # perf-lint: allow dynamic_call once per clip
		return p == null or not _alive(p) or not game.call(&"respawn_time_set", int(c["victim"])))  # perf-lint: allow dynamic_call once per clip


## The clip is only cut post_seconds after the death, so a respawn at once would beat it: a person is held for the
## death view (cl_killview_delay) from the death itself, clip or none, and may skip it (Space). Bots are back at once.
func watch_body(victim: int) -> void:
	if not rules.enabled or game == null or game.call(&"respawn_time_set", victim) or _is_bot(victim):  # perf-lint: allow dynamic_call once per death
		return
	var tick: int = game.call(&"current_tick")  # perf-lint: allow dynamic_call once per death
	super._hold(victim, tick + ceili(FcSpectate.killview_delay * float(tick_rate)))


func _is_bot(id: int) -> bool:
	if id >= int(game.get(&"BOT_SESSION_BASE")):  # perf-lint: allow dynamic_call once per death
		return true
	var p: FcPlayer = game.call(&"player_for", id)  # perf-lint: allow dynamic_call once per death
	return p != null and (p.has_meta(&"bot") or p.has_meta(&"offline_bot"))


## A client starts the replay cl_killview_delay after the death, not when the clip arrives (post_seconds after it), so
## the respawn is held that much longer. The server cannot read a client's cvar: this is the default's worth.
func _hold(victim: Variant, until: int) -> void:
	if game != null and game.call(&"respawn_time_set", int(victim)):  # perf-lint: allow dynamic_call once per clip
		return
	super(victim, until + ceili(maxf(FcSpectate.killview_delay - rules.post_seconds, 0.0) * float(tick_rate)))


## One tick's [method record]; call every tick. Each player keeps a row every 1/record_hz on its own tick, so 64 eyes
## are never built at once. [param time] is in seconds on the kills' clock (FcGame.sim_sec): tick / rate jumps at a
## rate change, and a clip cut then found no sample.
func record_tick(tick: int, rate: int, time: float) -> void:
	# The same rounding as GSKillViewRing.is_due, so a player's turn is never refused as too soon.
	var turns := maxi(ceili(float(rate) * (1.0 / rules.record_hz - 0.0001)), 1)
	if stagger:
		_turns = turns
		_turn = posmod(tick, turns)
	elif posmod(tick, turns) != 0:
		return
	record(time)
	_turns = 1
	_turn = 0


func record(time: float) -> void:
	if not rules.enabled or game == null or not is_instance_valid(game) or GSKillViewRing.AUX != KillPov.SIZE:
		super.record(time)
		return
	# gs-sim keeps only the ring's aux: the killcam bodies read theirs when they ask (KillPov.aux_of_tick).
	var native := FcKillViewNative.available()
	var cursor := Vector2(0.5, 0.5)
	var named: Variant = null
	if native:
		if ask_due_only:
			named = _native.take(game, _turns, _turn, time, ring, cursor)
		if named == null:
			named = _native.due(game, _turns, _turn)
	for p: FcPlayer in game.call(&"players") if named == null else named:
		if _turns > 1 and posmod(p.player_id, _turns) != _turn:
			continue
		if not _alive(p) or (ask_due_only and not ring.is_due(p.player_id, time)):
			continue
		if not (native and ring.is_due(p.player_id, time) and _native.add(p, ring._tracks.get(p.player_id))):
			_script_eyes.append(p)
	if native:
		_script_eyes.append_array(_native.flush(time, ring, cursor))
	if not _script_eyes.is_empty():
		_record_script(time, cursor)
		_script_eyes.clear()


## The samples of [member _script_eyes], built here one by one.
func _record_script(time: float, cursor: Vector2) -> void:
	var fine: bool = FcFrameProbe.fine
	var eyes_us := 0
	var aux_us := 0
	var ring_us := 0
	var t := Time.get_ticks_usec() if fine else 0
	for p in _script_eyes:
		var xf := eye_transform(p)
		var fov := KillPov.fov_of(p)
		if fine:
			var now := Time.get_ticks_usec()
			eyes_us += now - t
			t = now
		KillPov.fill_aux(p)
		KillPov.keep_tick_aux(p)
		if fine:
			var now := Time.get_ticks_usec()
			aux_us += now - t
			t = now
		var _kept := ring.record(p.player_id, time, xf, fov, cursor, KillPov.aux_buf)
		if fine:
			var now := Time.get_ticks_usec()
			ring_us += now - t
			t = now
	if fine:
		var now := Time.get_ticks_usec()
		eyes_us += now - t
		FcFrameProbe.lap(&"kv_eyes", now - eyes_us)
		FcFrameProbe.lap(&"kv_aux", now - aux_us)
		FcFrameProbe.lap(&"kv_ring", now - ring_us)


func forget(id: Variant) -> void:
	super.forget(id)
	_native.forget(id)


## Where [param p]'s eye is and looks: the motor's eye, else eye height above the feet.
static func eye_transform(p: FcPlayer) -> Transform3D:
	var st: GSFpsState = p.controller.state
	var eye: Vector3 = p.controller.motor.eye_position(st) if p.controller.motor != null else st.position + Vector3(0.0, FcPlayer.eye_height(), 0.0)
	return Transform3D(Basis.from_euler(Vector3(deg_to_rad(st.pitch), deg_to_rad(st.yaw), 0.0)), eye)


static func _alive(p: FcPlayer) -> bool:
	return p.health.alive and p.controller != null and p.controller.state != null


## [member eyes_fn]: every living eye the ring keeps now ([method eye_due]; every one outside [method record]), as dictionaries.
func _eyes() -> Array:
	var eyes: Array = []
	if game == null or not is_instance_valid(game):
		return eyes
	for p: FcPlayer in game.call(&"players"):
		if not _alive(p) or (ask_due_only and not eye_due(p.player_id)):
			continue
		eyes.append({"id": p.player_id, "transform": eye_transform(p), "fov": KillPov.fov_of(p), "aux": KillPov.aux_of_tick(p, GSKillViewRing.AUX, true)})
	return eyes
