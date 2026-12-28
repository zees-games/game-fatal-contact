extends RefCounted

## The shots a killcam replays: where each body's gun stood and pointed the frame its fire count moved,
## kept for the recording window only and capped, so a kill's data is a few kilobytes at most.

## Most shots kept at once (GSSimFcKillcamLog holds the same number).
const MAX_SHOTS := 96

const FcSideLoops := preload("fc_side_loops.gd")

## Where the replay's flash, tracer and spark are drawn from; the client sets it.
var parent: Node = null
var fx: AwShotFx = null
## A body's [feet, yaw, pitch, alive, eye height] row, for a shooter whose gun is not drawn (set by the bodies' hooks).
var state_fn: Callable = Callable():
	set(value):
		state_fn = value
		if _log != null:
			_log.state_fn = value
## Newest last: {t, id, origin, dir, serial}. Read by suites and tools only.
var shots: Array[Dictionary]:
	get:
		var none: Array[Dictionary] = []
		return none if _log == null else _log.rows()

## The recorded shots, in gs-sim.
var _log: Object = FcSideLoops.make_native(&"GSSimFcKillcamLog", &"record")


## Notes a shot for every body whose fire count moved since the last call: one native call a frame.
func record(now: float, players: Array) -> void:
	if _log != null:
		_log.record(now, players)


## The recorded shot of [param id] nearest [param at] that has not been replayed yet; {} when none was recorded.
func take(id: int, at: float) -> Dictionary:
	return {} if _log == null else _log.take(id, at)


## Draws [param shot] as a live shot: the muzzle flash, a tracer to what it hit and a spark there.
func play_shot(shot: Dictionary, p: Node, kind: int) -> void:
	if parent == null or not is_instance_valid(parent) or not parent.is_inside_tree():
		return
	_build_fx()
	fx.exclude_carrier(p)
	var held: Object = p.get(&"held")
	if held != null:
		fx.set(&"sounds", held.get(&"sounds"))
	var dir: Vector3 = shot["dir"]
	var weapon: StringName = held.call(&"equipped") if held != null and held.has_method(&"equipped") else &"rifle"
	fx.play_remote(kind, Transform3D(Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT), shot["origin"]), dir, weapon)


func _build_fx() -> void:
	if fx == null or not is_instance_valid(fx):
		fx = AwShotFx.new()
		fx.name = "KillcamShotFx"
		parent.add_child(fx)


## Builds the replay's flash, tracer and spark pools now (under a loading cover) instead of on the first replayed
## shot, which made them in the middle of a kill view; returns their meshes and materials for the cover to draw.
func warm() -> Array:
	if parent == null or not is_instance_valid(parent) or not parent.is_inside_tree():
		return []
	_build_fx()
	return GSRenderWarmup.collect(fx)


## Forgets everything, for a new match.
func clear() -> void:
	if _log != null:
		_log.clear()
