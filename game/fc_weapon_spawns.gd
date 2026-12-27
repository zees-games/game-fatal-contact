extends Node
## The map's authored weapons (the `weapon_spawn` profile): each lies on its point until someone takes it, then comes back after its respawn time. Server only.

const FcContent := preload("fc_content.gd")
const FcMapLayer := preload("fc_map_layer.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const CHANNEL := &"fc.weapon_spawns"

var game: Object = null
## Point id -> the drop standing on it; and drop id -> point id.
var _on_point: Dictionary = {}
var _drop_point: Dictionary = {}
## Point id -> seconds until it refills.
var _waiting: Dictionary = {}
## `sv_native_spawn_waits`: GSSimDeadlines holds the waits instead of [member _waiting], read at each [method refresh]; null walks them here.
var _due: Object = null
## Its key -> point id, and back.
var _due_ids: Array[String] = []
var _due_keys: Dictionary[String, int] = {}
## The clock its waits are due on, in nanoseconds: it runs while one is held.
var _clock_ns := 0
var _points: Dictionary = {}
var _rules: GSWeaponDropRules = null
var _wired: GSWeaponDrops = null


## Reads the shown map's points and lays out every weapon; call after a map change or a live edit.
func refresh() -> void:
	var drops: GSWeaponDrops = game.get("weapon_drops") if game != null else null
	if drops == null or not drops.is_authority:
		return
	if _wired != drops:
		_wired = drops
		drops.removed.connect(_on_removed)
	# Lift only this layer's own weapons: what players dropped stays where it lies.
	for id: int in _drop_point.keys():
		drops.remove(id)
	_on_point.clear()
	_drop_point.clear()
	_waiting.clear()
	_due = FcSideLoops.create(FcSideLoops.spawn_waits, &"GSSimDeadlines")
	_due_ids.clear()
	_due_keys.clear()
	_points.clear()
	var map: Object = game.get("map")
	var stack: Object = game.get("player_stack")
	if map == null or stack == null:
		return
	for p: Dictionary in FcMapLayer.weapon_points(stack.get("weapon_spawn_overrides"), String(map.get("id"))):
		_points[p["id"]] = p
		_fill(str(p["id"]))
	set_physics_process(true)


func _fill(point_id: String) -> void:
	var p: Dictionary = _points.get(point_id, {})
	var def: GSWeaponDef = FcContent.weapon_table().get(FcContent.Roles.stand_in(StringName(p.get("weapon", "")))) as GSWeaponDef
	if def == null:
		GSLog.warn(CHANNEL, "unknown weapon on a map point", {"point": point_id, "weapon": p.get("weapon", "")})
		return
	if _rules == null:
		_rules = _copy_rules(game.get("weapon_drop_rules") as GSWeaponDropRules)
	_rules.lifetime = 0.0
	_rules.max_count = 0
	var state := Dictionary()
	state["id"] = def.id
	state["magazine"] = def.magazine
	state["reserve"] = def.reserve
	var id := _wired.spawn(state, p["position"] + Vector3.UP * 0.3, Vector3.ZERO, 0, _rules)
	_wired.pin(id)
	_on_point[point_id] = id
	_drop_point[id] = point_id


static func _copy_rules(src: GSWeaponDropRules) -> GSWeaponDropRules:
	var out := GSWeaponDropRules.new()
	for prop: Dictionary in src.get_property_list():
		if int(prop["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			out.set(prop["name"], src.get(prop["name"]))
	return out


func _on_removed(drop_id: int, _taker: int) -> void:
	if not _drop_point.has(drop_id):
		return
	var point_id: String = _drop_point[drop_id]
	_drop_point.erase(drop_id)
	_on_point.erase(point_id)
	var wait := float(_points.get(point_id, {}).get("respawn_sec", 0.0))
	if wait <= 0.0:
		return
	if _due == null:
		_waiting[point_id] = wait
		return
	if not _due_keys.has(point_id):
		_due_keys[point_id] = _due_ids.size()
		_due_ids.append(point_id)
	_due.call(&"set_due", _due_keys[point_id], _clock_ns + roundi(wait * 1e9))


func _physics_process(delta: float) -> void:
	if _due != null:
		_refill_due(delta)
		return
	if _waiting.is_empty():
		return
	for point_id: String in _waiting.keys():
		_waiting[point_id] = float(_waiting[point_id]) - delta
		if float(_waiting[point_id]) <= 0.0:
			_waiting.erase(point_id)
			_fill(point_id)


## [method _physics_process] with the waits in gs-sim: only the points due this tick come back, in the order they emptied.
func _refill_due(delta: float) -> void:
	if int(_due.call(&"size")) == 0:  # perf-lint: allow dynamic_call GSSimDeadlines may be missing, so it is not a type here
		return
	_clock_ns += roundi(delta * 1e9)
	var due: PackedInt64Array = _due.call(&"due", _clock_ns)  # perf-lint: allow dynamic_call the same
	for key: int in due:
		_due.call(&"clear", key)  # perf-lint: allow dynamic_call the same, only on a refill
		_fill(_due_ids[key])
