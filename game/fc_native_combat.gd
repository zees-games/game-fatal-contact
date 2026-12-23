extends "res://addons/gs_combat/resolve/gs_combat_native_world.gd"
## gs-combat's native half on the built-in maps too: a floor and boxes ([GSTraceFlat]) go over as `GSSimWorld.set_flat_walls`.
## Loaded by path (fc_rust_shots.gd): a gs-combat without the script it extends must still load the game.

const FLAT_TRACE := preload("res://addons/gs_combat/trace/gs_trace_flat.gd")
const SURFACE_ROW := 5

## Whether this gs-sim runs a tick's shots in spans (`shots_until`), so the script's own can come in between.
var spans := false
## This tick's rows the script has to resolve, and why.
var dropped: Dictionary[int, String] = {}
## Rows whose weapon changed its kind of round since its last shot of the tick: `[weapon, round, zones]`, sent when their span starts.
var fresh: Dictionary[int, Array] = {}  # perf-lint: allow untyped_array a number and two packed rows


func open(sim_world: Object) -> bool:
	var fits := super.open(sim_world)
	spans = fits and sim_world.has_method(&"shots_until")  # perf-lint: allow dynamic_call once per world
	return fits


## [method run] up to and without row [param until].
func run_span(from: int, until: int) -> int:
	if fresh.has(from):
		var round_of := fresh[from]
		fresh.erase(from)
		if not _set_round(round_of[0], round_of[1], round_of[2]):
			return from
	if not spans:
		return run(from)
	var stop: int = world.shots_until(from, until)
	_index_rows()
	if stop >= 0:
		handed_back += 1
	return stop


func _index_rows() -> void:
	_hurts = world.hurts()
	_marks = world.marks()
	_hurt_at.clear()
	_mark_at.clear()
	for at in range(_hurts.size() - HURT, -1, -HURT):
		_hurt_at[int(_hurts[at])] = at
	for at in range(_marks.size() - MARK, -1, -MARK):
		_mark_at[int(_marks[at])] = at
	for index: int in world.refused():
		_dead[index] = true


## The base's proofs, a shot at a time: one the world cannot run is [member dropped], and the rest of the tick stays native.
func _send_rounds(fired: PackedFloat64Array, by_row: Dictionary[int, GSShot]) -> String:
	dropped.clear()
	fresh.clear()
	var rows := by_row.keys()
	rows.sort()
	var seen: Dictionary[int, Array] = {}  # perf-lint: allow all a number and two packed rows, only on a tick with a shot
	for index: int in rows:
		var shot := by_row[index]
		var pen := _pen_of(shot)
		var why := _unfit(fired, index * FIRED, shot, pen)
		if not why.is_empty():
			dropped[index] = why
			continue
		var weapon := int(fired[index * FIRED + 2])
		var now: Array = [weapon, _pen_row(pen), _zone_row(pen)]  # perf-lint: allow all a number and two packed rows, once per shot
		if seen.has(weapon):
			if seen[weapon] != now:
				fresh[index] = now
		elif not _set_round(weapon, now[1], now[2]):
			return "a weapon's rounds were refused"
		seen[weapon] = now
	return ""


func _unfit(fired: PackedFloat64Array, at: int, shot: GSShot, pen: GSPenetration) -> String:
	if shot.deferred or shot.tick < 0:
		return "a round that flies"
	if not _as_fired(fired, at, shot):
		return "a listener changed the shot"
	var believed: Vector3 = manager._origins.get(shot.attacker, shot.origin)
	if believed.distance_to(shot.origin) > manager.config.max_origin_error:
		return "a shot from somewhere else than its shooter"
	if pen != null and not _same_walls(pen):
		return "a round with its own table of materials"
	return ""


func _set_round(weapon: int, row: PackedFloat64Array, zones: PackedFloat64Array) -> bool:
	if _pens.has(weapon) and _pens[weapon] == row and _zones[weapon] == zones:
		return true
	if not world.set_rounds(weapon, row, zones, false):
		return false
	_pens[weapon] = row
	_zones[weapon] = zones
	return true


## The flat trace in play, or null: a map with a physics space, a trace of the game's own, or a gs-sim without flat walls.
func _flat() -> GSTraceFlat:
	var trace := manager.trace as GSTraceFlat
	if trace == null or trace.get_script() != FLAT_TRACE or not world.has_method(&"set_flat_walls"):  # perf-lint: allow dynamic_call only on a tick with a shot; gs-sim is reached by name
		return null
	return trace


## The base's refusals, less the one about the trace. Keep the two lists alike.
func _hooks() -> String:
	if _flat() == null:
		return super._hooks()
	if manager.pass_through_fn.is_valid():
		return "pass_through_fn is set"
	if manager.limb_target_fn.is_valid():
		return "limb_target_fn is set"
	if manager.rewind_fn.is_valid() and not shown.is_valid():
		return "rewind_fn is set and nothing says who was shown where"
	if manager.resolver.adjust.is_valid() and manager.resolver.adjust != adjust_known:
		return "resolver.adjust is not the known one"
	if not manager.is_authority:
		return "not the authority"
	return ""


func _send_space() -> String:
	var trace := _flat()
	if trace == null:
		return super._send_space()
	var key: Array[int] = [trace.get_instance_id(), trace.boxes.hash(), trace.box_materials.hash(), hash(trace.floor_y),  # perf-lint: allow alloc only on a tick with a shot
		manager.sheet_thickness.hash()]
	if key == _space_key:
		return ""
	var corners := PackedVector3Array()
	var rows := _material_row(&"")
	for i in trace.boxes.size():
		corners.append(trace.boxes[i].position)
		corners.append(trace.boxes[i].size)
		rows.append_array(_material_row(trace.box_materials[i] if i < trace.box_materials.size() else &""))
	if not world.set_flat_walls(corners, rows, trace.floor_y):
		return "the map's boxes were refused"
	world.set_shown(shown)
	_space_key = key
	return ""


## What a round meets in a wall of [param material]: the base's `_surface` without a collider.
func _material_row(material: StringName) -> PackedFloat64Array:
	var number := _materials.find(material)
	if number < 0:
		number = _materials.size()
		_materials.append(material)
	var sheets := manager.sheet_thickness
	var row := PackedFloat64Array()
	row.resize(SURFACE_ROW)
	row[0] = number
	row[1] = _walls.resistance_of(material) if _walls != null else 0.0
	row[2] = float(_walls != null and _wall_ricochets.has(String(material)))
	row[3] = float(sheets.get(material, sheets.get(String(material), 0.0)))
	return row
