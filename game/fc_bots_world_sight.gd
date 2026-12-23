extends "fc_bots_world_nav.gd"
## The bots' sight: the line-of-sight ray a brain asks, on the main thread or on a worker, over the map's PVS, the
## jail glass rule and gs-sim's native sight ray. [code]fc_bots_world.gd[/code]'s World is this with the contacts.

const FcBotPvs := preload("fc_bot_pvs.gd")


class SightWorld:
	extends NavWorld

	## The map's PVS before each sight ray (cvar `fc_bot_pvs`), bound by World.refresh.
	var pvs := FcBotPvs.new()
	## Whether the jail glass rule applies to rays on workers, set by World.par_begin.
	var _par_glass: bool = false

	func _los_par(from: Vector3, to: Vector3) -> bool:
		if _par_glass:
			_ray_lock.lock()
			var shut := _los_cell.blocks(_par_space, from, to)
			_ray_lock.unlock()
			if shut:
				return false
		if not _par_physics:
			return _par_trace.line_of_sight(from, to)
		var distance := from.distance_to(to)
		if distance <= 0.0001:
			return true
		var glass := _glass_of_trace()
		var base: int = _par_trace.collision_mask
		return _ray_par(from, from + (to - from) / distance * distance, (base & ~glass.glass_mask) if glass != null else base).is_empty()

	func line_of_sight(from: Vector3, to: Vector3) -> bool:
		if not sight_blockers.is_empty() and _in_smoke(from, to):
			return false
		if par:
			if pvs.active != null and not pvs.open(from, to):
				return _pvs_ruled_out(from, to)
			return _los_par(from, to)
		var t_los := Time.get_ticks_usec()
		var seen := _pvs_ruled_out(from, to) if pvs.active != null and not pvs.open(from, to) else _line_of_sight(from, to)
		FcFrameProbe.add(&"bot_los", t_los)
		return seen

	## The sight blockers (smoke clouds) as x, y, z, radius rows, packed again only when one starts or ends; par_begin's
	## bind packs them before a worker reads them.
	var _smoke := PackedFloat64Array()
	var _smoke_stamp: int = 0

	func _smoke_rows() -> PackedFloat64Array:
		var stamp := sight_stamp()
		if stamp != _smoke_stamp:
			_smoke_stamp = stamp
			_smoke = PackedFloat64Array()
			for id: int in sight_blockers:
				var b: Dictionary = sight_blockers[id]  # perf-lint: allow untyped_array gs-bot's own store, read when a smoke starts or ends
				var c: Vector3 = b["center"]
				for v: float in [c.x, c.y, c.z, float(b["radius"])]:  # perf-lint: allow alloc once per smoke
					var _full := _smoke.append(v)
		return _smoke

	## Whether a sight blocker lies on the line, as [method GSBotWorld.line_of_sight] asks it.
	func _in_smoke(from: Vector3, to: Vector3) -> bool:
		var rows := _smoke_rows()
		for i in range(0, rows.size(), 4):
			if segment_hits_sphere(from, to, Vector3(rows[i], rows[i + 1], rows[i + 2]), rows[i + 3]):
				return true
		return false

	## A sight the map's PVS ruled out: blocked; with `fc_bot_pvs_verify`, the ray's own answer, a clear one counted.
	func _pvs_ruled_out(from: Vector3, to: Vector3) -> bool:
		if not FcBotPvs.verify:
			return false
		var seen := _los_par(from, to) if par else _line_of_sight(from, to)
		FcBotPvs.ruled_out_but(seen)
		return seen

	func _line_of_sight(from: Vector3, to: Vector3) -> bool:
		if _los_at != _tick:
			_los_bind()
		# Bots inside the jail cell cannot see out through its glass; the trace itself ignores that layer for sight.
		var root := _cell_root()
		if root != null and _los_cell_space != null and _los_cell.blocks(_los_cell_space, from, to):
			return false
		if _los_ray != null:
			return _sight_ray(_los_ray, from, to)
		if _los_trace != null:
			return _los_trace.line_of_sight(from, to)
		return true

	## What sight asks of the game, looked up by name once a tick (and again on a map change) rather than on every
	## ray: the shot trace, that trace when it is a plain physics one ([method _sight_ray]), the jail glass rule and
	## the map's collision root.
	var _los_at: int = -2
	var _los_trace: GSTrace = null
	var _los_ray: GSTracePhysics = null
	var _los_cell: GSMapGlassSight = null
	var _los_root: Node3D = null

	func _los_bind() -> void:
		_los_at = _tick
		var combat: Variant = game.get(&"combat")  # perf-lint: allow dynamic_call once a tick, not per ray
		var trace: Variant = (combat as Object).get(&"trace") if combat is Object else null  # perf-lint: allow dynamic_call once a tick, not per ray
		_los_trace = trace as GSTrace if trace is GSTrace else null
		_los_ray = trace as GSTracePhysics if trace is GSTracePhysics and _plain_sight_trace(trace as Object) else null
		var rules: Variant = game.get(&"glass_rules")  # perf-lint: allow dynamic_call once a tick, not per ray
		_los_cell = rules as GSMapGlassSight if rules is GSMapGlassSight else null
		var map: Variant = game.get(&"map")  # perf-lint: allow dynamic_call once a tick, not per ray
		var root: Variant = (map as Object).get(&"collision_root") if map is Object else null  # perf-lint: allow dynamic_call once a tick, not per ray
		_los_root = root as Node3D if root is Node3D else null
		var in_tree := _los_root != null and _los_root.is_inside_tree()
		_los_cell_space = _los_root.get_world_3d().direct_space_state if in_tree else null  # perf-lint: allow singleton_lookup once a tick, not per ray
		var ray_world: World3D = _los_ray._world if _los_ray != null else null
		_los_ray_space = ray_world.direct_space_state if ray_world != null else null  # perf-lint: allow singleton_lookup once a tick, not per ray

	func _shot_trace() -> GSTrace:
		if _los_at != _tick:
			_los_bind()
		return _los_trace

	func _on_map_changed(_map: Object) -> void:
		_los_at = -2
		_sight_at = -1
		_nav_at = -2
		_graph_at = -2

	## The map's collision root when the jail glass rule is on and the root is in the tree, else null.
	func _cell_root() -> Node3D:
		if _los_cell == null or not _los_cell.block_sight or _los_root == null or not is_instance_valid(_los_root):
			return null
		return _los_root if _los_root.is_inside_tree() else null

	## A trace's sight glass ([code]fc_glass_trace.gd[/code]'s), or null.
	static func _trace_glass(trace: Object) -> GSMapGlassSight:
		var g: Variant = trace.get(&"glass") if trace != null else null  # perf-lint: allow dynamic_call once a tick or per par_begin, not per ray
		return g as GSMapGlassSight if g is GSMapGlassSight and (g as GSMapGlassSight).glass_mask != 0 else null

	## The trace's own line_of_sight is a [GSHitbox.Hit] world ray: two Hit objects and, on a hit, the surface's
	## material looked up, all of which a yes/no sight drops. Only the plain physics trace and the glass one (whose
	## sight ray leaves the glass layer out) take this path; any other trace keeps its own rules.
	const _GLASS_TRACE := preload("fc_glass_trace.gd")
	var _sight_query: PhysicsRayQueryParameters3D = null
	## The collision root's and the sight ray's physics spaces, looked up by _los_bind once a tick.
	var _los_cell_space: PhysicsDirectSpaceState3D = null
	var _los_ray_space: PhysicsDirectSpaceState3D = null
	## The sight mask of [member _mask_trace] on tick [member _mask_at] (its glass is looked up by name).
	var _mask_trace: GSTracePhysics = null
	var _mask_at: int = -2
	var _mask: int = 0

	static func _plain_sight_trace(trace: Object) -> bool:
		var script: Variant = trace.get_script()
		return script == _GLASS_TRACE or script == GSTracePhysics

	## [method GSTrace.line_of_sight] on a [GSTracePhysics] (and [code]fc_glass_trace.gd[/code]'s sight mask), the
	## same answer from one ray query; headless_bots checks both agree.
	func _sight_ray(trace: GSTracePhysics, from: Vector3, to: Vector3) -> bool:
		var offset := to - from
		var distance := offset.length()
		if distance <= 0.0001:
			return true
		# The hot caller passes this tick's _los_ray, whose space _los_bind looked up; any other trace (or a call
		# before this tick's bind) looks its own world up, and with no world asks the trace itself, never "clear".
		var space: PhysicsDirectSpaceState3D = _los_ray_space if trace == _los_ray and _los_at == _tick else null
		if space == null:
			var w: World3D = trace._world
			space = w.direct_space_state if w != null else null  # perf-lint: allow singleton_lookup only off the bound hot path
			if space == null:
				return trace.line_of_sight(from, to)
		if trace != _mask_trace or _mask_at != _tick:
			_mask_trace = trace
			_mask_at = _tick
			_mask = _sight_mask(trace)
		if _sight_query == null:
			_create_sight_query()
		_sight_query.from = from
		_sight_query.to = from + offset / distance * distance
		_sight_query.collision_mask = _mask
		_sight_query.exclude = trace.exclude_rids
		return space.intersect_ray(_sight_query).is_empty()

	## Makes the sight ray's query once a world: bodies only, not from inside.
	func _create_sight_query() -> void:
		_sight_query = PhysicsRayQueryParameters3D.new()
		_sight_query.collide_with_areas = false
		_sight_query.collide_with_bodies = true
		_sight_query.hit_from_inside = false

	## The physics trace's collision mask without its sight glass layer.
	static func _sight_mask(trace: GSTracePhysics) -> int:
		var glass := _trace_glass(trace)
		return trace.collision_mask & ~glass.glass_mask if glass != null else trace.collision_mask

	## Whether a native mind may ask sight of gs-sim's [code]GSSimSightRay[/code] (when loaded) in place of
	## [method line_of_sight]; off: every ray goes through script (scale128 [code]--native-sight 0[/code]).
	static var native_sight: bool = true
	## The native ray (a GSSimSightRay), made once when the class is loaded; null: script only.
	var _sight_native: Object = null
	var _sight_tried: bool = false
	## The native ray's [code]clear[/code], made with it.
	var _sight_clear: Callable = Callable()
	## [method sight_callable]'s answer while a tick's brains think on workers, bound by [method par_begin].
	var _sight_par: Callable = Callable()
	## [method sight_callable]'s answer on the main thread, bound once per tick ([member _sight_at]).
	var _sight_main: Callable = Callable()
	var _sight_at: int = -1
	## [method sight_stamp] at the last bind: a smoke set off later in the tick binds again.
	var _sight_stamp: int = 0
	## Whether the native ray was last handed a sight blocker.
	var _sight_smoke: bool = false

	## gs-bot's hook: the native ray's [code]clear[/code] when this world's sight is the one plain engine ray
	## [method _sight_ray] / [method _los_par] ask (a plain physics or glass trace; the jail glass rule goes with it),
	## bound to that ray's space, mask and exclusions; else [method line_of_sight]. The same answer to the bit.
	func sight_callable() -> Callable:
		if par:
			return _sight_par
		var stamp := sight_stamp()
		if _sight_at != _tick or _sight_stamp != stamp or not _sight_main.is_valid():
			_sight_at = _tick
			_sight_stamp = stamp
			_sight_main = _sight_bind()
		return _sight_main

	## The native ray bound to this moment's trace, or [method line_of_sight] when the ray does not answer the same.
	func _sight_bind(for_par: bool = false) -> Callable:
		var script_sight := line_of_sight
		var _packed := _smoke_rows()
		if not native_sight:
			return script_sight
		if not _sight_tried:
			_sight_tried = true
			_create_sight_native()
		if _sight_native == null or not _bind_spheres():
			return script_sight
		# The jail glass rule, as _line_of_sight (main thread: the collision root's space) and _los_par
		# (par_begin's space) ask it: the native ray asks it too, for rays from inside the cell.
		if _los_at != _tick:
			_los_bind()
		var trace := _los_ray
		if trace == null:
			return script_sight
		var root := _cell_root()
		var cell: GSMapGlassSight = _los_cell if root != null else null
		var cell_space: PhysicsDirectSpaceState3D = null
		if cell != null:
			cell_space = _par_space if for_par else _los_cell_space
		var space := _los_ray_space
		# GSSimSightRay is a native class only some builds have, so it is called untyped, once a tick.
		_sight_native.bind(space, _sight_mask(trace), trace.exclude_rids, _ray_lock,  # perf-lint: allow dynamic_call once a tick, not per ray
				cell_space, cell.glass_mask if cell != null else 0, cell.centre if cell != null else Vector3.ZERO,
				cell.radius if cell != null else 0.0, cell.radius + cell.margin if cell != null else 0.0)
		return _sight_clear

	## Makes gs-sim's sight ray when this build has it, and its [code]clear[/code] as a callable.
	func _create_sight_native() -> void:
		if ClassDB.class_exists(&"GSSimSightRay"):
			_sight_native = ClassDB.instantiate(&"GSSimSightRay")
			_sight_clear = Callable(_sight_native, &"clear")

	## Hands the native ray this world's sight blockers; false when there are some and this gs-sim's ray cannot take
	## them, so script asks them.
	func _bind_spheres() -> bool:
		var rows := _smoke_rows()
		if rows.is_empty() and not _sight_smoke:
			return true
		if not _sight_native.has_method(&"set_spheres"):
			return false
		_sight_native.call(&"set_spheres", rows)  # perf-lint: allow dynamic_call at most once a tick, while a smoke is up; only newer gs-sims have it
		_sight_smoke = not rows.is_empty()
		return true
