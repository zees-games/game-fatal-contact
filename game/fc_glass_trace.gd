extends GSTracePhysics
## The physics shot trace with the jail glass rule: a ray fired from inside the cell is stopped by the glass layer, one from outside passes it.

## The rule and the cell; null or an empty cell leaves the trace as GSTracePhysics.
var glass: GSMapGlassSight = null
## The lying weapons [member drops_observer] pushes, both set by FcWeaponDropWiring.hook_shots.
var drops: GSWeaponDrops = null
var drops_observer: Callable = Callable()
var _sight_query := false
var _base_mask := 1
var _sight: Object = null
var _sight_missing := false
var _flight: Object = null
var _flight_missing := false


## A map's physics props are on their own layer: a shot, a grenade and a sight line on such a map stop at them too.
func bind_from_node(node: Node3D) -> void:
	super(node)
	if node.has_meta(&"phys_rows"):
		collision_mask |= GSPhysicsLayout.shooter_3d().layer_mask(&"prop")


func _world_ray(from: Vector3, direction: Vector3, max_distance: float) -> GSHitbox.Hit:
	if glass == null or glass.glass_mask == 0:
		return super(from, direction, max_distance)
	_base_mask = collision_mask
	# Sight has its own switch (sv_glass_block_sight, applied by sight_fn); a shot uses sv_glass_block_shots.
	collision_mask = (_base_mask & ~glass.glass_mask) if _sight_query else glass.shot_mask(from, _base_mask)
	var hit := super(from, direction, max_distance)
	collision_mask = _base_mask
	return hit


## Every layer [method _world_ray] ever tests: native bullet flight hands a bullet that meets one back to the script ray.
func batch_mask() -> int:
	return collision_mask if glass == null else collision_mask | glass.glass_mask


## gs-sim's spawn sight bound to this trace for [param tick], eyes [param eye] up: the answers [method ray] gives, a pair asked
## once a tick. Null without the library, outside a physics step, or for a glass rule of another script.
func spawn_sight(tick: int, eye: float) -> Object:
	if _sight_missing or _world == null or (glass != null and glass.get_script() != GSMapGlassSight):
		return null
	if _sight == null:
		if not GSSim.has(&"spawn_sight"):
			_sight_missing = true
			return null
		_sight = ClassDB.instantiate(&"GSSimSpawnSight")
	var space := _world.direct_space_state  # perf-lint: allow node_lookup the space changes with the map, asked once a question
	if space == null:
		return null
	_sight.begin(tick, space, collision_mask, exclude_rids, eye, _pushes())
	if glass != null:
		_sight.cell(glass.glass_mask, glass.world_mask, glass.centre, glass.radius, glass.block_shots)
	return _sight


## gs-sim's flight of a dropped flag bound to this trace for one tick, with [param rules] (gravity, friction, bounce, radius,
## probe height) told once. Its rays are [method _world_ray]'s, which no observer hears. Null as for [method spawn_sight].
func flag_flight(rules: PackedFloat64Array) -> Object:
	if _flight_missing or _world == null or (glass != null and glass.get_script() != GSMapGlassSight):
		return null
	if _flight == null:
		if not GSSim.has(&"flag_flight"):
			_flight_missing = true
			return null
		_flight = ClassDB.instantiate(&"GSSimFlagFlight")
		_flight.set_rules(rules[0], rules[1], rules[2], rules[3], rules[4])
	var space := _world.direct_space_state  # perf-lint: allow node_lookup the space changes with the map, asked once a tick with a flag in the air
	if space == null:
		return null
	_flight.begin(space, collision_mask, exclude_rids)
	if glass != null:
		_flight.cell(glass.glass_mask, glass.world_mask, glass.centre, glass.radius, glass.block_shots)
	return _flight


## Whether the observer has anything to do: ours only with a weapon lying about.
func _pushes() -> bool:
	if ray_observer.is_valid() and ray_observer == drops_observer:
		return is_instance_valid(drops) and drops.count() > 0
	return ray_observer.is_valid()


## Tells the observer the rays [method spawn_sight] asked, as [method ray] would have.
# native-twin: GSSimSpawnSight.tell_sight_rays
func tell_sight_rays() -> void:
	if not _pushes():
		return
	_sight.tell_sight_rays(ray_observer, drops_observer, drops)


## What the observer acts on, for native bullet flight (gs-weapon 96, the only caller). Empty for an observer not ours: then
## every bullet flies in script.
func watched_bounds() -> Array:
	if not is_instance_valid(drops) or ray_observer != drops_observer:
		return []
	return drops.call(&"bounds")  # perf-lint: allow dynamic_call gs-weapon 96 API, once a tick for all bullets


# hot-script: hook a game may override it: stock answer native in gs_combat/resolve.rs and fc_tick/flags.rs. Per-tick work here: WRITE IT IN RUST.
func line_of_sight(from: Vector3, to: Vector3) -> bool:
	_sight_query = true
	var seen := super(from, to)
	_sight_query = false
	return seen
