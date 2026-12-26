extends Node3D
## Client only: a canopy over every player under a parachute, your own included, and what becomes of it afterwards.
## Who is under one is looked for ten times a second; an open canopy is carried by the engine (a [RemoteTransform3D]
## on the wearer's body) and everything it does is a tween, so there is no per-player script work in the frame.

const FcPlayer := preload("fc_player.gd")
const FcParachuteMode := preload("fc_parachute_mode.gd")
const FcParachuteCanopy := preload("fc_parachute_canopy.gd")

const SCAN_SECONDS := 0.1
## Ground this close under a wearer who let go counts as landed, metres: above a hop.
const LANDED_REACH := 2.0
const OPEN_SECONDS := 0.55
const SETTLE_SECONDS := 1.1
## How long a landed canopy lies before the wind takes it.
const REST_SECONDS := 2.0
const AWAY_SECONDS := 2.8

## The presentation, whose `client` is asked for `game` and `player` (it is given after this is built).
var presentation: Node = null

## Wearer instance id -> [wearer, canopy, carrier, opening tween].
var _open: Dictionary[int, Array] = {}
## The local player's own canopy follows the drawn eye rather than the tick's body.
var _own: Node3D = null
var _own_player: FcPlayer = null


func _ready() -> void:
	# After the players have been presented, so your own canopy is placed on this frame's eye.
	process_priority = 100
	set_process(false)
	var timer := Timer.new()
	timer.wait_time = SCAN_SECONDS
	timer.autostart = true
	timer.timeout.connect(_scan)
	add_child(timer)
	# Builds the shared mesh and shader now, not on the first opening.
	FcParachuteCanopy.new().free()


## Takes every canopy down at once: a new round or another map.
func clear() -> void:
	for child in get_children():
		if child is Timer:
			continue
		child.queue_free()
	for entry: Array[Object] in _open.values():
		if is_instance_valid(entry[2]):
			(entry[2] as Node).queue_free()
	_open.clear()
	_own = null
	set_process(false)


# native-twin: GSSimParachute.place
func _process(_delta: float) -> void:
	if _own == null or not is_instance_valid(_own_player):
		set_process(false)
		return
	var lib := FcParachuteMode.native()
	if lib != null:
		lib.call(&"place", _own_player, _own, _own_player.eye_height()) # perf-lint: allow dynamic_call an optional native class
		return
	if _own_player.view == null:
		return
	var yaw := _own_player.controller.state.yaw
	if _own_player.view_now != null:
		yaw = (_own_player.view_now as Vector2).x
	_own.global_position = _own_player.view.global_position - Vector3(0.0, _own_player.eye_height(), 0.0)
	_own.rotation.y = deg_to_rad(yaw)


# hot-script: client drawing, four property reads
static func _under_canopy(p: FcPlayer) -> bool:
	return p.controller != null and p.controller.state.mode == p.chute.mode_id and p.is_alive() and not p.unsent


# native-twin: GSSimParachute.scan
func _scan() -> void:
	var client: Variant = presentation.client if presentation != null else null
	var game: Variant = client.game if client != null else null
	if game == null:
		return
	var local: Variant = client.player
	var lib := FcParachuteMode.native()
	if lib != null:
		_apply(lib.call(&"scan", game.players(), _open, _own), local) # perf-lint: allow dynamic_call an optional native class
		return
	for p: FcPlayer in game.players():
		if _under_canopy(p) and not _open.has(p.get_instance_id()):
			_deploy(p, p == local)
	for key: int in _open.keys():
		var entry: Array[Object] = _open[key]
		var wearer: Variant = entry[0]
		if not is_instance_valid(wearer) or wearer.unsent:
			_open.erase(key)
			_drop(entry)
		elif not _under_canopy(wearer):
			_open.erase(key)
			_release(entry)
		elif entry[1] != _own and not is_instance_valid(entry[2]):
			# A rebuilt body took the carrier with it.
			entry[2] = _carry(wearer, entry[1])


## What [code]GSSimParachute.scan[/code] found: players to open a canopy over, then keys to drop, release and carry.
# hot-script: walks only what changed, ten times a second
func _apply(found: Array, local: Variant) -> void:  # perf-lint: allow untyped_array the scan's mixed answer
	for p: FcPlayer in found[0]:
		_deploy(p, p == local)
	for key: int in found[1]:
		var gone: Array[Object] = _open[key]
		_open.erase(key)
		_drop(gone)
	for key: int in found[2]:
		var loose: Array[Object] = _open[key]
		_open.erase(key)
		_release(loose)
	for key: int in found[3]:
		var entry: Array[Object] = _open[key]
		entry[2] = _carry(entry[0] as FcPlayer, entry[1] as Node3D)


# hot-script: builds scene nodes and a tween, once per canopy opened
func _deploy(p: FcPlayer, own: bool) -> void:
	var canopy := FcParachuteCanopy.new()
	add_child(canopy)
	var carrier: RemoteTransform3D = null
	if own:
		_own = canopy
		_own_player = p
		set_process(true)
		_process(0.0)
	else:
		carrier = _carry(p, canopy)
	canopy.set_amount(&"inflate", 0.0)
	var tween := canopy.create_tween()
	tween.tween_method(func(v: float) -> void: canopy.set_amount(&"inflate", v), 0.0, 1.0, OPEN_SECONDS) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var entry: Array[Object] = [p, canopy, carrier, tween]  # perf-lint: allow alloc once per canopy opened
	_open[p.get_instance_id()] = entry


# hot-script: builds one engine node
func _carry(p: FcPlayer, canopy: Node3D) -> RemoteTransform3D:
	var body: Node3D = p.body_mesh if p.body_mesh != null else p
	var carrier := RemoteTransform3D.new()
	carrier.update_scale = false
	body.add_child(carrier)
	carrier.remote_path = carrier.get_path_to(canopy)
	return carrier


## Takes a canopy away unseen: its wearer left, or is no longer sent to this client.
# hot-script: frees scene nodes, once per canopy
func _drop(entry: Array[Object]) -> void:
	if is_instance_valid(entry[2]):
		(entry[2] as Node).queue_free()
	if entry[1] == _own:
		_own = null
		set_process(false)
	if is_instance_valid(entry[1]):
		(entry[1] as Node).queue_free()


## Cuts a canopy loose: landed, it falls into a heap behind the wearer and lies there before drifting off; let go in
## the air (the key, or death), it folds and drifts off straight away.
# hot-script: scene nodes and tweens, once per canopy let go
func _release(entry: Array[Object]) -> void:
	var canopy: FcParachuteCanopy = entry[1]
	if is_instance_valid(entry[2]):
		(entry[2] as Node).queue_free()
	if canopy == _own:
		_own = null
		set_process(false)
	if not is_instance_valid(canopy):
		return
	var opening := entry[3] as Tween
	if opening != null:
		opening.kill()
	var wearer: Variant = entry[0]
	var ground := _ground_under(wearer) if is_instance_valid(wearer) else NAN
	var landed := not is_nan(ground)
	if landed:
		canopy.global_position.y = ground
	var inflate: Variant = (canopy.material_override as ShaderMaterial).get_shader_parameter(&"inflate")
	var from := 1.0 if inflate == null else float(inflate)

	var settle := canopy.create_tween()
	if landed:
		settle.tween_method(func(v: float) -> void: canopy.set_amount(&"inflate", v), from, 1.0, 0.2)
		settle.tween_method(func(v: float) -> void: canopy.set_amount(&"slump", v), 0.0, 1.0, SETTLE_SECONDS) \
				.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
		settle.tween_interval(REST_SECONDS)
	else:
		settle.tween_method(func(v: float) -> void: canopy.set_amount(&"inflate", v), from, minf(from, 0.25), 0.4)
	settle.tween_callback(func() -> void: _float_away(canopy))


## The height a wearer let go of the canopy to stand on, or NAN in the air. Looks a little way down: the wearer may
## have hopped again before this scan saw the landing.
# hot-script: one probe, once per canopy let go
static func _ground_under(wearer: FcPlayer) -> float:
	var state := wearer.controller.state
	if state.is_grounded():
		return state.position.y
	var hit := wearer.controller.motor.probe(state, state.position, Vector3.DOWN * LANDED_REACH)
	return state.position.y - LANDED_REACH * hit.fraction if hit.hit else NAN


# hot-script: tweens a scene node, once per canopy let go
func _float_away(canopy: FcParachuteCanopy) -> void:
	var drift := Vector3(randf_range(-4.0, 4.0), randf_range(6.0, 9.0), randf_range(-4.0, 4.0))
	var away := canopy.create_tween().set_parallel(true)
	away.tween_property(canopy, "position", canopy.position + drift, AWAY_SECONDS) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	away.tween_property(canopy, "rotation", canopy.rotation + Vector3(0.35, randf_range(-1.2, 1.2), 0.3), AWAY_SECONDS)
	# It picks itself up out of the heap as the air gets under it.
	var lying: Variant = (canopy.material_override as ShaderMaterial).get_shader_parameter(&"slump")
	var from := 0.0 if lying == null else float(lying)
	away.tween_method(func(v: float) -> void: canopy.set_amount(&"slump", v), from, from * 0.45, AWAY_SECONDS)
	away.tween_method(func(v: float) -> void: canopy.set_amount(&"fade", v), 1.0, 0.0, AWAY_SECONDS * 0.6) \
			.set_delay(AWAY_SECONDS * 0.4)
	away.chain().tween_callback(canopy.queue_free)
