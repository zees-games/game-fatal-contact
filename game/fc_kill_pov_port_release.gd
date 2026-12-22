extends RefCounted
## A parked kill-view rig runs no frames, so nothing told its wall-free pass that the idle time was over: its port kept a
## screen-size render target (colour, depth, MSAA) until the rig was used again. Asked once more after that time, it lets go.

## Seconds past the overlay's idle time a parked rig's port is asked to let go, so the ask never comes just short of it.
const MARGIN := 0.1


## Asks [param rig], parked in [param pool] under [param view], to let go of its port once the idle time is over.
static func later(view: Node, pool: Array, rig: AwViewModel) -> void:
	if AwViewOverlay.release_idle_sec > 0.0:
		_ask_at(view, pool, rig.get_instance_id(), Time.get_ticks_msec() + int((AwViewOverlay.release_idle_sec + MARGIN) * 1000.0)) # perf-lint: allow all once a park


static func _ask_at(view: Node, pool: Array, id: int, due_ms: int) -> void:
	if view.is_inside_tree():
		var wait := maxf((due_ms - Time.get_ticks_msec()) / 1000.0, 0.01)
		view.get_tree().create_timer(wait, true, false, true).timeout.connect(_release.bind(view.get_instance_id(), pool, id, due_ms)) # perf-lint: allow all once a park


## The overlay reads the wall clock; a tree timer adds up frame deltas, and the first one after a hitch counts time from
## before the park. A timer that rang early waits out the rest, or the port would be told "not yet" and never asked again.
static func _release(view_id: int, pool: Array, id: int, due_ms: int) -> void:
	var view := instance_from_id(view_id) as Node
	var rig := instance_from_id(id) as AwViewModel
	if view == null or rig == null or not pool.has(rig):
		return
	if Time.get_ticks_msec() < due_ms:
		_ask_at(view, pool, id, due_ms)
		return
	rig.on_reset()
