extends Node

## `net_probe.tscn -- --moves`: which movement states the client sees on other players in a real match, and what their
## figures drew for each. Reads the client's copies only; the server's own count of each state is printed beside it.

const FcPlayer := preload("../game/fc_player.gd")

const WALL_RUN := 100
const SLIDE := 101
## Added to a mode's number for a player more than half crouched.
const CROUCHED := 50

## Kind (see kind_of) to ticks on the server, and kind to figure state to clip to frames drawn.
var _server_ticks: Dictionary[int, int] = {}
var _drawn: Dictionary[int, Dictionary] = {}
var _no_wall_side := 0
## Player to the move poses its figure was handed (dash, launch, wall jump).
var _posed: Dictionary[int, Dictionary] = {}
var _stale := 0
## Set by the probe: returns [server players, client players, the client's own player].
var players := Callable()


## Runs after everything else in the frame: before it, the ticks have moved the states on and the poses are last frame's.
func _init() -> void:
	process_priority = 1 << 20


func _process(_delta: float) -> void:
	if players.is_valid():
		var now: Array = players.call()
		note(now[0], now[1], now[2])


func note(server_players: Array, client_players: Array, own: Node) -> void:
	for p: FcPlayer in server_players:
		if p.is_alive():
			var on_server := kind_of(p)
			_server_ticks[on_server] = _server_ticks.get(on_server, 0) + 1
	for p: FcPlayer in client_players:
		if p != own:
			_posed[p.get_instance_id()] = p.move_poses_drawn
		if p == own or not p.is_alive() or p.figure == null or p.body_mesh == null or not p.body_mesh.visible:
			continue
		# A far or unseen body is posed every few frames only, and a near one's figure may wait for its clip's rate, its own
		# skipped frames or the frame's budget: its pose is then of an older state than the one read here.
		if Engine.get_process_frames() != p._stride_frame or p._anim_owed > 0.0 or p.figure._owed > 0.0 \
				or FcPlayer._batch_figures.has(p.figure):
			_stale += 1
			continue
		var kind := kind_of(p)
		if not _drawn.has(kind):
			_drawn[kind] = {}
		var states: Dictionary = _drawn[kind]
		if not states.has(p.figure.state):
			states[p.figure.state] = {}
		var clips: Dictionary = states[p.figure.state]
		clips[p.figure.clip] = int(clips.get(p.figure.clip, 0)) + 1
		if kind == WALL_RUN and p.controller.state.wall_normal == Vector3.ZERO:
			_no_wall_side += 1


static func kind_of(p: FcPlayer) -> int:
	var state := p.controller.state
	if state.is_wall_running():
		return WALL_RUN
	if state.is_sliding():
		return SLIDE
	return state.mode + (CROUCHED if state.crouch_fraction > 0.5 else 0)


static func _label(kind: int) -> String:
	if kind == WALL_RUN:
		return "wall run"
	if kind == SLIDE:
		return "slide"
	return "mode %d%s" % [kind % CROUCHED, " crouched" if kind >= CROUCHED else ""]


func report() -> void:
	for kind: int in _server_ticks:
		print("MOVES %-18s server %6d | drawn on others %s" % [_label(kind), _server_ticks[kind], str(_drawn.get(kind, {}))])
	for kind: int in _drawn:
		if not _server_ticks.has(kind):
			print("MOVES %-18s server      0 | drawn on others %s" % [_label(kind), str(_drawn[kind])])
	var poses: Dictionary[StringName, int] = {}
	for counts: Dictionary in _posed.values():
		for named: StringName in counts:
			poses[named] = poses.get(named, 0) + int(counts[named])
	print("MOVES poses started on others: %s" % str(poses))
	print("MOVES wall run frames with no wall side: %d" % _no_wall_side)
	print("MOVES posed on an earlier frame, not counted: %d" % _stale)
