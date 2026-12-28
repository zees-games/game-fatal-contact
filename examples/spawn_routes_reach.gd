extends RefCounted
## Where one player can walk on a map from one of his spawns, for headless_spawn_routes: a flood over the real collision with his own hull,
## which stops at a shut door, has the real player stand in what opens it, and goes on through while he stands there.

const FcPlayerTunables := preload("../game/fc_player_tunables.gd")

const CELL := 0.6
const LIFTS: Array[float] = [0.06, 0.42, 1.1]
const DROP := 60.0
## A cell this close to a mover's box is tried again once it moved.
const NEAR_DOOR := 3.0
const MAX_CELLS := 400000
const SIDES: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
const FAR := Vector3(0.0, 4000.0, 0.0)
const PUSHED: Array[String] = ["teleport", "push"]

## What stopped the last walk, for the failure line.
var why := ""

var _suite: Node
var _game = null
var _who := 0
var _goals: Array[Dictionary] = []
var _space: PhysicsDirectSpaceState3D
var _io: GSMapIO = null
var _movers: Array[GSMapMoverNode] = []
var _volumes: Array[GSMapVolumeNode] = []
var _climbs: Array[AABB] = []
var _query := PhysicsShapeQueryParameters3D.new()
var _height := 0.0
var _info := {}

## Cells known to lead to an objective, from any earlier spawn.
var _good := {}
## This walk's cells: key to feet, and to the key they were reached from.
var _at := {}
var _from := {}
var _ahead: Array[Vector4i] = []
var _tried := {}
var _hits := {}
var _opened := {}
var _most := 0


func _init(suite: Node, game, who: int, goals: Array[Dictionary]) -> void:
	_suite = suite
	_game = game
	_who = who
	_goals = goals
	_space = (game.map.collision_root as Node3D).get_world_3d().direct_space_state
	_height = FcPlayerTunables.stand_height_m()
	var hull := CapsuleShape3D.new()
	hull.radius = FcPlayerTunables.radius_m() * 0.9
	hull.height = _height - 0.04
	_query.shape = hull
	# his own mask, so the team barriers stop him where they stop his side
	_query.collision_mask = game.player_for(who).controller.tunables.collision_mask
	if game.map_io == null:
		return
	_io = game.map_io.world.io
	for e: GSMapEntity in _io.entities:
		if e is GSMapMoverNode and e.is_bound():
			_movers.append(e)
	for n: GSMapVolumeNode in game.map_io.world.volumes.nodes:
		if n.volume.kind in ["multiple", "once", "teleport", "push", "hurt"]:
			_volumes.append(n)
	_climbs.append_array(game.map_io.world.volumes.ladder_boxes())
	_climbs.append_array(game.map_io.world.volumes.water_boxes())


func describe() -> String:
	return "%d cells at most, %d doors opened" % [_most, _opened.size()]


## Whether the player gets from [param spawn] to an objective, or to where an earlier spawn already did.
func walks_out(spawn: Vector3) -> bool:
	_at.clear()
	_from.clear()
	_ahead.clear()
	_tried.clear()
	_hits.clear()
	why = ""
	for body: Dictionary in _game.map_io.bodies() if _io != null else []:
		if int(body["id"]) == _who:
			_info = body.duplicate()
	var feet := _floor_under(spawn + Vector3(0.0, 0.3, 0.0))
	if not feet.is_finite():
		why = " (no floor under it)"
		return false
	var won := _visit(feet, Vector4i.MAX) or _flood()
	while not won and not _hits.is_empty():
		won = await _work_next()
	_most = maxi(_most, _at.size())
	if not won and not _at.is_empty():
		why = " (%d cells, %d switches tried, nearest shut: %s)" % [_at.size(), _tried.size(), _shut_near()]
	return won


func _key(at: Vector3) -> Vector4i:
	return Vector4i(roundi(at.x / CELL), roundi(at.y / 0.45), roundi(at.z / CELL), 0)


func _free(feet: Vector3) -> bool:
	_query.transform = Transform3D(Basis.IDENTITY, feet + Vector3(0.0, _height * 0.5 + 0.02, 0.0))
	_query.motion = Vector3.ZERO
	return _space.intersect_shape(_query, 1).is_empty()


func _sweep(feet: Vector3, by: Vector3) -> float:
	_query.transform = Transform3D(Basis.IDENTITY, feet + Vector3(0.0, _height * 0.5 + 0.02, 0.0))
	_query.motion = by
	return _space.cast_motion(_query)[0]


func _floor_under(from: Vector3) -> Vector3:
	if not _free(from):
		return Vector3.INF
	var part := _sweep(from, Vector3.DOWN * DROP)
	return Vector3.INF if part >= 1.0 else from + Vector3.DOWN * DROP * part


## Adds a standing place; true when it is an objective or known to lead to one.
func _visit(feet: Vector3, from: Vector4i) -> bool:
	var key := _key(feet)
	if _at.has(key):
		return false
	if _at.size() >= MAX_CELLS or _touch(feet):
		return false
	_at[key] = feet
	_from[key] = from
	_ahead.append(key)
	var there := _good.has(key)
	for g: Dictionary in _goals:
		var to: Vector3 = (g["at"] as Vector3) - feet
		if Vector2(to.x, to.z).length() <= float(g["radius"]) and absf(to.y) <= 2.5:
			there = true
	if there:
		var back := key
		while back != Vector4i.MAX:
			_good[back] = true
			back = _from[back]
	return there


## Notes the triggers at [param feet] still to be tried; true when it kills him to stand there.
func _touch(feet: Vector3) -> bool:
	if _info.is_empty():
		return false
	_info["position"] = feet
	for i in _volumes.size():
		var n := _volumes[i]
		if (_hits.has(i) or _tried.has(i)) and n.volume.kind != "hurt":
			continue
		if not n.active() or not n._touches(_info) or not n._admits(_io, _info):
			continue
		if n.volume.kind == "hurt":
			return true
		_hits[i] = feet
	return false


func _flood() -> bool:
	while not _ahead.is_empty():
		if _step(_ahead.pop_back()):
			return true
	return false


func _step(key: Vector4i) -> bool:
	var feet: Vector3 = _at[key]
	for side in SIDES:
		var by := Vector3(side.x * CELL, 0.0, side.y * CELL)
		for lift in LIFTS:
			var up := feet + Vector3(0.0, lift, 0.0)
			if not _free(up):
				break
			if _sweep(up, by) < 1.0:
				continue
			var down := _floor_under(up + by)
			if down.is_finite():
				if _visit(down, key):
					return true
				break
	for box in _climbs:
		if box.grow(0.5).has_point(feet + Vector3(0.0, 0.5, 0.0)):
			var up := feet + Vector3(0.0, 0.5, 0.0)
			if _free(up) and _visit(up, key):
				return true
	return false


## Has the player stand in the next trigger his walk came to, and walks on through whatever that opened while he is there.
func _work_next() -> bool:
	var i: int = _hits.keys()[0]
	var spot: Vector3 = _hits[i]
	_hits.erase(i)
	_tried[i] = true
	var other: int = _suite.BLUE if _who == _suite.RED else _suite.RED
	if _volumes[i].volume.kind in PUSHED:
		return await _let_go(spot, other)
	var before := _poses()
	for _k in 12:
		var last := _poses()
		await _suite.hold(_game, {_who: spot, other: FAR}, 0.5)
		var now := _poses()
		if _try_again(before, now) or _flood():
			await _step_away(other)
			return true
		if _k > 1 and now == last:
			break
	await _step_away(other)
	return false


func _step_away(other: int) -> void:
	await _suite.hold(_game, {_who: FAR, other: FAR}, 0.05)


func _let_go(spot: Vector3, other: int) -> bool:
	await _suite.hold(_game, {_who: spot, other: FAR}, 0.05)
	await _suite.hold(_game, {other: FAR}, 3.0)
	var p = _game.player_for(_who)
	if not p.is_alive():
		return false
	var down := _floor_under((p.controller.state.position as Vector3) + Vector3(0.0, 0.1, 0.0))
	await _step_away(other)
	return down.is_finite() and (_visit(down, _key(spot)) if _from.has(_key(spot)) else _visit(down, Vector4i.MAX)) or _flood()


func _poses() -> Array:
	return _movers.map(func(m: GSMapMoverNode) -> Transform3D: return m.node.global_transform if is_instance_valid(m.node) else Transform3D(Basis(), Vector3(m.fraction_at(_io.now, _io.rate), 0.0, 0.0)))


## Puts the places beside every mover that changed back on the list, and takes those standing on one along with it.
func _try_again(before: Array, now: Array) -> bool:
	var boxes: Array[AABB] = []
	for i in _movers.size():
		if before[i] != now[i]:
			var m := _movers[i]
			_opened[m.index] = true
			if m.mover.kind == GSMapMover.KIND_SPIN:
				continue
			boxes.append((m.hit_frame * AABB(-m.hit_half, m.hit_half * 2.0)).grow(NEAR_DOOR))
	if boxes.is_empty():
		return false
	for key: Vector4i in _at.keys():
		var feet: Vector3 = _at[key]
		for box in boxes:
			if not box.has_point(feet + Vector3(0.0, 0.9, 0.0)):
				continue
			_ahead.append(key)
			for up: float in [1.5, 3.0, 4.5, 6.0, 9.0, 12.0]:
				var top := _floor_under(feet + Vector3(0.0, up, 0.0))
				if top.is_finite() and top.y > feet.y + 0.5 and _on_mover(top) and _visit(top, key):
					return true
			break
	return false


func _on_mover(feet: Vector3) -> bool:
	var ray := PhysicsRayQueryParameters3D.create(feet + Vector3(0.0, 0.3, 0.0), feet - Vector3(0.0, 0.4, 0.0), _query.collision_mask)
	var hit := _space.intersect_ray(ray)
	if hit.is_empty():
		return false
	for m in _movers:
		if is_instance_valid(m.node) and (m.node == hit["collider"] or m.node.is_ancestor_of(hit["collider"])):
			return true
	return false


func _shut_near() -> String:
	var out := PackedStringArray()
	for m in _movers:
		var box := (m.hit_frame * AABB(-m.hit_half, m.hit_half * 2.0)).grow(0.8)
		if _opened.has(m.index) or out.size() >= 4:
			continue
		for feet: Vector3 in _at.values():
			if box.has_point(feet + Vector3(0.0, 0.9, 0.0)):
				out.append("%s %s #%d%s" % [m.classname, m.targetname, m.index, " locked" if m.locked else ""])
				break
	return ", ".join(out)
