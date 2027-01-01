extends "res://addons/gs_combat/resolve/gs_combat_native_world.gd"
## gs-combat's native half on the built-in maps too: a floor and boxes ([GSTraceFlat]) go over as `GSSimWorld.set_flat_walls`.
## Loaded by path (fc_rust_shots.gd): a gs-combat without the script it extends must still load the game.

const FLAT_TRACE := preload("res://addons/gs_combat/trace/gs_trace_flat.gd")
const SURFACE_ROW := 5

## Whether this gs-sim runs a tick's shots in spans (`shots_until`), so the script's own can come in between.
var spans := false


func open(sim_world: Object) -> bool:
	var fits := super.open(sim_world)
	spans = fits and sim_world.has_method(&"shots_until")  # perf-lint: allow dynamic_call once per world
	return fits


## [method run] up to and without row [param until].
func run_span(from: int, until: int) -> int:
	return _rows.run_span(self, world, from, until, spans)


## The base's proofs, a shot at a time: one the world cannot run is left to the script, and the rest of the tick stays native.
func _send_rounds(fired: PackedFloat64Array, by_row: Dictionary[int, GSShot]) -> String:  # hot-script: rules not on a traced tick path (events, setup or a script override). Per-tick work here: WRITE IT IN RUST.
	return _rows.send_rounds(self, world, fired, by_row, true)


## The flat trace in play, or null: a map with a physics space, a trace of the game's own, or a gs-sim without flat walls.
# hot-script: rules checked once per match or owner: what the script overrides. Per-tick work here: WRITE IT IN RUST.
func _flat() -> GSTraceFlat:
	var trace := manager.trace as GSTraceFlat
	if trace == null or trace.get_script() != FLAT_TRACE or not world.has_method(&"set_flat_walls"):  # perf-lint: allow dynamic_call only on a tick with a shot; gs-sim is reached by name
		return null
	return trace


## The base's refusals, less the one about the trace. Keep the two lists alike.
# hot-script: rules checked once per match or owner: what the script overrides. Per-tick work here: WRITE IT IN RUST.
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


func _send_space() -> String:  # hot-script: rules not on a traced tick path (events, setup or a script override). Per-tick work here: WRITE IT IN RUST.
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
func _material_row(material: StringName) -> PackedFloat64Array:  # hot-script: rules not on a traced tick path (events, setup or a script override). Per-tick work here: WRITE IT IN RUST.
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
