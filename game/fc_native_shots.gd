extends GSPelletTracer
## The combat manager's pellet tracer walked in GameSpice Sim (`GSSimShots`, `sv_native_shots`), its event rows applied as
## [code]GSPelletTracer._step_body[/code] would. The script tracer is the specification and the fallback: switch off, no library,
## another hitbox layout or a pane on the line, and the pellet goes to [code]super[/code].

const FcPlayer := preload("fc_player.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcShotProof := preload("fc_shot_proof.gd")

const CHANNEL := "fc.native_shots"
const CLASS := &"GSSimShots"

## Set from `sv_native_shots`; false runs the script tracer.
var enabled := true

var _native: Object = null
var _proof: FcShotProof = null
var _stride := 20
var _missing_logged := false
## Pellets walked natively (not sent to the script): what a parity check reads to know the native path ran.
var native_pellets := 0
## True proves the cache (a box prune and an owner lookup per set) before every shot, the old way; false proves it once per physics frame and, before
## every other shot of that frame, only that the set list still names the same sets in the same order.
var prove_every_shot := false
## Cache proofs and rebuilds run, for the parity test.
var proofs := 0
var rebuilds := 0

# The hitbox cache, in m._set_list order: the set and box nodes the rows name, and what built it.
var _sets: Array[GSHitboxSet] = []
var _roots: Array[Node3D] = []
var _players: Array[FcPlayer] = []
var _boxes: Array[GSHitbox] = []
var _box_base := PackedInt32Array()
var _entities := PackedInt64Array()
var _layout_ok := false
## The physics frame the cache was last proved current on; -1 when it must be proved again.
var _proved_frame := -1
## Cache indices by the instance id of a set and of its entity owner (GSTrace._is_excluded's two matches).
var _index_of: Dictionary[int, PackedInt32Array] = {}
var _owner_ids := PackedInt64Array()

# Group names behind the group index of each box row, and the reverse.
var _groups: Array[StringName] = []
var _group_index: Dictionary[StringName, int] = {}

# Materials behind the material index of each world hit, and per index what this shot's round makes of it.
var _materials: Array[StringName] = []
var _material_index: Dictionary[StringName, int] = {}
var _mat_resistance := PackedFloat64Array()
var _mat_ricochet := PackedByteArray()
var _mat_sheet := PackedFloat64Array()
var _mat_known := PackedByteArray()

# The library reads the poses itself (gs-sim's pose_live), and _roots, _sets reached it with the last rebuild.
var _has_live := false
var _nodes_ok := false
## The shot [method begin_shot] posed and no pellet has been traced of yet.
var _posed_shot: GSShot = null

# Per shot.
var _synced_shot: GSShot = null
var _shot_ok := false
var _shot_pen: GSPenetration = null
var _poses := PackedFloat64Array()
var _set_rows := PackedFloat64Array()
var _box_rows := PackedFloat64Array()
var _pen_params := PackedFloat64Array()
var _zones := PackedFloat64Array()
var _skip_sets := PackedInt32Array()
var _row := PackedFloat64Array()
var _miss := PackedFloat64Array()
var _world_fn: Callable


func _init(manager: GSCombatManager) -> void:
	super(manager)
	_world_fn = _world_row
	_row.resize(12)
	_pen_params.resize(12)
	if ClassDB.class_exists(CLASS):
		_native = ClassDB.instantiate(CLASS)
	if _native == null or not _native.has_method(&"walk"):
		_native = null
		return
	_stride = int(ClassDB.class_get_integer_constant(CLASS, &"STRIDE"))
	_native.call(&"set_world", _world_fn)
	_has_live = _native.has_method(&"pose_live")
	_proof = FcShotProof.new(manager)


## Whether pellets are walked natively when [member enabled]: the library is loaded and has the class.
func is_native() -> bool:
	return _native != null


## gs-combat 8 asks this inside the rewind, before it looks for bodies at the muzzle: every set's pose is read here, natively.
func begin_shot(shot: GSShot) -> bool:
	_posed_shot = null
	if not enabled or _native == null or not _has_live:
		return false
	if not _pose():
		_proved_frame = -1
		return false
	_posed_shot = shot
	return true


## The library's walker with every set posed where it is now, for a sweep that is not a shot (FcProjectileRows); null when it
## does not hold them.
func posed() -> Object:
	if _native == null or not _has_live:
		return null
	_posed_shot = null
	if _pose() and _nodes_ok:
		return _native
	_proved_frame = -1
	return null


## The sets whose bounds hold [param point], after a [method begin_shot] that said true.
func sets_near(point: Vector3, out: Array[GSHitboxSet]) -> void:
	var near: PackedInt32Array = _native.call(&"sets_near", point)
	for i in near:
		out.append(_sets[i])


## Whether [method nearest_to_line] can answer for [param shot]: the native path just traced it, over live nodes.
func measures(shot: GSShot) -> bool:
	return enabled and _nodes_ok and _shot_ok and shot == _synced_shot


## The GSSimShots behind [method nearest_to_line], for a library class that measures by itself.
func library() -> Object:
	return _native


## `[entity, lateral, along]` of the living player nearest the line of a shot, where they stand now; empty for nobody.
func nearest_to_line(origin: Vector3, direction: Vector3, chest: Vector3, attacker: int) -> PackedFloat64Array:
	return _native.call(&"nearest_to_line", origin, direction, chest, attacker)


func trace_pellet(shot: GSShot, pellet: int, type: GSDamageType, pen: GSPenetration, excluded: Array) -> void:
	FcNativePhases.tally(FcNativePhases.SHOTS, enabled and _native != null)
	if not enabled:
		super(shot, pellet, type, pen, excluded)
		return
	if _native == null:
		if not _missing_logged:
			_missing_logged = true
			if ClassDB.class_exists(FcNativePhases.LIBRARY_PROBE):
				GSLog.error(CHANNEL, "sv_native_shots is on but GameSpice Sim has no GSSimShots.walk; hitscan runs the script tracer", {})
			else:
				GSLog.warn(CHANNEL, "gs-sim library not loaded; hitscan runs the script tracer", {})
		super(shot, pellet, type, pen, excluded)
		return
	if shot != _synced_shot or pellet == 0:
		_synced_shot = shot
		_shot_ok = (_posed_shot == shot or _pose()) and _arm(pen, excluded)
		_posed_shot = null
		if not _shot_ok:
			_proved_frame = -1
	if not _shot_ok:
		super(shot, pellet, type, pen, excluded)
		return

	var lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var rows: PackedFloat64Array = _native.call(&"walk", pellet, shot.origin, shot.pellets[pellet], shot.max_range, _skip_sets)
	if lap != 0: lap = FcFrameProbe.lap(&"sh_walk", lap)
	var count := rows.size() / _stride
	for r in count:
		if rows[r * _stride] == 9.0:
			super(shot, pellet, type, pen, excluded)
			return
	native_pellets += 1
	for r in count:
		_apply(rows, r * _stride, shot, pellet, type)
	if lap != 0: FcFrameProbe.lap(&"sh_apply", lap)


## Brings the cache and the poses up to now. False sends the shot to the script.
func _pose() -> bool:
	var sets: Array[GSHitboxSet] = m._set_list
	var lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	var frame := Engine.get_physics_frames()
	if prove_every_shot or frame != _proved_frame or sets != _sets:
		_proved_frame = -1
		proofs += 1
		if not _cache_current(sets) and not _rebuild(sets):
			return false
		_proved_frame = frame
	if lap != 0: lap = FcFrameProbe.lap(&"sh_cache", lap)
	if not _layout_ok:
		return false

	if _nodes_ok:
		var read := bool(_native.call(&"pose_live"))
		if lap != 0: FcFrameProbe.lap(&"sh_poses", lap)
		return read
	return _pose_by_rows(sets, lap)


## The poses gathered here for a library without pose_live.
func _pose_by_rows(sets: Array[GSHitboxSet], lap: int) -> bool:
	var n := sets.size()
	_poses.resize(n * 14)
	for i in n:
		var set_node := sets[i]
		var at := i * 14
		var root := _roots[i]
		var live := set_node != null and is_instance_valid(set_node) and root != null and is_instance_valid(root)
		_poses[at] = 1.0 if live and set_node.enabled else 0.0
		if not live:
			continue
		# _put_basis inline: one call less per set and shot.
		var t := root.global_transform
		var b := t.basis
		_poses[at + 1] = b.x.x
		_poses[at + 2] = b.y.x
		_poses[at + 3] = b.z.x
		_poses[at + 4] = b.x.y
		_poses[at + 5] = b.y.y
		_poses[at + 6] = b.z.y
		_poses[at + 7] = b.x.z
		_poses[at + 8] = b.y.z
		_poses[at + 9] = b.z.z
		_poses[at + 10] = t.origin.x
		_poses[at + 11] = t.origin.y
		_poses[at + 12] = t.origin.z
		var player := _players[i]
		_poses[at + 13] = player._fit_k if player != null else -1.0
	if lap != 0: lap = FcFrameProbe.lap(&"sh_poses", lap)
	var posed := bool(_native.call(&"set_poses", _poses))
	if lap != 0: FcFrameProbe.lap(&"sh_setposes", lap)
	return posed


## Hands over this shot's exclusions and what its round can pass. False sends the shot to the script.
func _arm(pen: GSPenetration, excluded: Array) -> bool:
	var lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	_skip_excluded(excluded)
	_shot_pen = pen
	_mat_known.fill(0)
	if pen == null:
		_native.call(&"clear_pen")
		if lap != 0: FcFrameProbe.lap(&"sh_pen", lap)
		return true
	_pen_params[0] = pen.power
	_pen_params[1] = pen.max_depth
	_pen_params[2] = pen.body_cost
	_pen_params[3] = pen.speed
	_pen_params[4] = pen.reference_speed
	_pen_params[5] = pen.min_damage
	_pen_params[6] = pen.max_passes
	_pen_params[7] = pen.ricochet_angle
	_pen_params[8] = pen.ricochet_keep
	_pen_params[9] = pen.max_ricochets
	_pen_params[10] = 1.0 if m.ricochet_enabled else 0.0
	_pen_params[11] = 1.0 if m.penetration_players else 0.0
	_zones.resize(_groups.size())
	var fine: bool = m.rules.hitzones
	for g in _groups.size():
		var group := _groups[g] if fine else GSHitzone.coarse(_groups[g])
		_zones[g] = float(pen.body_zones.get(group, pen.body_zones.get(String(group), 1.0)))
	var penned := bool(_native.call(&"set_pen", _pen_params, _zones))
	if lap != 0: FcFrameProbe.lap(&"sh_pen", lap)
	return penned


## [code]GSTrace._is_excluded[/code] for every live set: skipped when the list holds the set or its entity. Looked up from
## the list's side (a shooter and a few pass-throughs) instead of asking all sets for their owner.
func _skip_excluded(excluded: Array) -> void:
	_skip_sets.resize(0)
	for node: Variant in excluded:
		if not is_instance_valid(node):
			continue
		var found: Variant = _index_of.get((node as Object).get_instance_id())
		if found == null:
			continue
		for i: int in (found as PackedInt32Array):
			if _skip_sets.has(i):
				continue
			var set_node := _sets[i]
			var root := _roots[i]
			if set_node != null and is_instance_valid(set_node) and root != null and is_instance_valid(root):
				_skip_sets.append(i)


static func _put_basis(out: PackedFloat64Array, at: int, t: Transform3D) -> void:
	# Basis rows, as the engine stores them: row i is (x[i], y[i], z[i]).
	var b := t.basis
	out[at] = b.x.x
	out[at + 1] = b.y.x
	out[at + 2] = b.z.x
	out[at + 3] = b.x.y
	out[at + 4] = b.y.y
	out[at + 5] = b.z.y
	out[at + 6] = b.x.z
	out[at + 7] = b.y.z
	out[at + 8] = b.z.z
	out[at + 9] = t.origin.x
	out[at + 10] = t.origin.y
	out[at + 11] = t.origin.z


## Whether the cache still names these sets, their boxes and their entities.
## native-twin: GSSimShotProof.current
func _cache_current(sets: Array[GSHitboxSet]) -> bool:
	var said := _proof.current(sets, _sets, _box_base, _entities, _owner_ids) if _proof != null else FcShotProof.ASK
	if said != FcShotProof.ASK:
		return said == FcShotProof.CURRENT
	if sets.size() != _sets.size():
		return false
	for i in sets.size():
		var set_node := sets[i]
		if set_node != _sets[i]:
			return false
		if set_node == null or not is_instance_valid(set_node):
			continue
		var boxes := set_node.hitboxes()
		if boxes.size() != _box_base[i + 1] - _box_base[i]:
			return false
		if _entities[i] != m._entity_id_of(_owner_of(set_node, boxes)):
			return false
		var owner := set_node.entity_owner()
		if (owner.get_instance_id() if owner != null else 0) != _owner_ids[i]:
			return false
	return true


func _owner_of(set_node: GSHitboxSet, boxes: Array[GSHitbox]) -> Node:
	return boxes[0].resolve_owner() if not boxes.is_empty() else set_node.entity_owner()


func _rebuild(sets: Array[GSHitboxSet]) -> bool:
	rebuilds += 1
	_sets = sets.duplicate()
	_roots.resize(sets.size())
	_players.resize(sets.size())
	_entities.resize(sets.size())
	_owner_ids.resize(sets.size())
	_owner_ids.fill(0)
	_index_of.clear()
	_box_base.resize(sets.size() + 1)
	_boxes.clear()
	_set_rows.resize(sets.size() * 20)
	_set_rows.fill(0.0)
	_box_rows.resize(0)
	_layout_ok = true
	for i in sets.size():
		_box_base[i] = _boxes.size()
		_roots[i] = null
		_players[i] = null
		_entities[i] = 0
		var set_node := sets[i]
		if set_node == null or not is_instance_valid(set_node):
			continue
		_index(set_node, i)
		var owner := set_node.entity_owner()
		if owner != null:
			_owner_ids[i] = owner.get_instance_id()
			if owner != set_node:
				_index(owner, i)
		var root := set_node.get_parent() as Node3D
		var boxes := set_node.hitboxes()
		if root == null:
			_layout_ok = false
			continue
		_roots[i] = root
		_players[i] = root as FcPlayer
		_entities[i] = m._entity_id_of(_owner_of(set_node, boxes))
		var at := i * 20
		_set_rows[at] = _entities[i]
		_set_rows[at + 1] = boxes.size()
		_set_rows[at + 2] = set_node.bounds_offset.x
		_set_rows[at + 3] = set_node.bounds_offset.y
		_set_rows[at + 4] = set_node.bounds_offset.z
		_set_rows[at + 5] = set_node.bounds_radius
		_put_basis(_set_rows, at + 7, set_node.transform)
		var player := _players[i]
		for box in boxes:
			# One level below the set, every box enabled: what the rows can say. Anything else is the script's.
			if box.get_parent() != set_node or not box.enabled:
				_layout_ok = false
			_boxes.append(box)
			var b := _box_rows.size()
			_box_rows.resize(b + 24)
			_box_rows[b] = box.shape
			_box_rows[b + 1] = box.radius
			_box_rows[b + 2] = box.height
			_box_rows[b + 3] = box.half_extents.x
			_box_rows[b + 4] = box.half_extents.y
			_box_rows[b + 5] = box.half_extents.z
			_box_rows[b + 6] = box.damage_scale
			_box_rows[b + 7] = box.precedence
			_box_rows[b + 8] = _group_of(box.effective_group())
			var fitted := player != null
			if fitted and not box.has_meta(&"stand_y"):
				# What fit_hitboxes_to_crouch records on its first fit, read before any fit has moved the box.
				box.set_meta(&"stand_y", box.position.y)
				box.set_meta(&"stand_h", box.height)
			_box_rows[b + 9] = float(box.get_meta(&"stand_y")) if fitted else NAN
			_box_rows[b + 10] = float(box.get_meta(&"stand_h")) if fitted else NAN
			_put_basis(_box_rows, b + 11, box.transform)
	_box_base[sets.size()] = _boxes.size()
	if not bool(_native.call(&"set_boxes", _set_rows, _box_rows)):
		_layout_ok = false
	_nodes_ok = _has_live and _layout_ok and _hand_nodes()
	return true


## The nodes behind the rows, for the library to read poses from. Untyped arrays: the call refuses typed ones.
func _hand_nodes() -> bool:
	var roots: Array = []  # perf-lint: allow alloc, untyped_array only when the roster or a hitbox changes
	var sets: Array = []  # perf-lint: allow alloc, untyped_array only when the roster or a hitbox changes
	var players := PackedByteArray()
	roots.assign(_roots)
	sets.assign(_sets)
	players.resize(_players.size())
	for i in _players.size():
		players[i] = 1 if _players[i] != null else 0
	return bool(_native.call(&"set_nodes", roots, sets, players))


func _index(node: Object, i: int) -> void:
	var id := node.get_instance_id()
	var at: PackedInt32Array = _index_of.get(id, PackedInt32Array())
	at.append(i)
	_index_of[id] = at


func _group_of(group: StringName) -> int:
	var at: int = _group_index.get(group, -1)
	if at < 0:
		at = _groups.size()
		_groups.append(group)
		_group_index[group] = at
	return at


## The world ray the native walk asks for: [code]m.trace._world_ray[/code], with what this shot's round makes of the material.
func _world_row(from: Vector3, direction: Vector3, max_distance: float) -> PackedFloat64Array:
	var hit: GSHitbox.Hit = m.trace._world_ray(from, direction, max_distance)
	if not hit.ok():
		return _miss
	var mat := _material_of(hit.material)
	var pane := hit.collider as Node
	var is_pane := pane != null and pane.has_method(&"hurt") and pane.has_method(&"is_broken")
	_row[0] = hit.distance
	_row[1] = hit.point.x
	_row[2] = hit.point.y
	_row[3] = hit.point.z
	_row[4] = hit.normal.x
	_row[5] = hit.normal.y
	_row[6] = hit.normal.z
	_row[7] = mat
	_row[8] = _mat_resistance[mat]
	_row[9] = _mat_ricochet[mat]
	_row[10] = _mat_sheet[mat]
	_row[11] = 1.0 if is_pane else 0.0
	return _row


func _material_of(material: StringName) -> int:
	var at: int = _material_index.get(material, -1)
	if at < 0:
		at = _materials.size()
		_materials.append(material)
		_material_index[material] = at
		_mat_resistance.resize(at + 1)
		_mat_ricochet.resize(at + 1)
		_mat_sheet.resize(at + 1)
		_mat_known.resize(at + 1)
		_mat_known[at] = 0
	if _mat_known[at] == 0:
		_mat_known[at] = 1
		var pen := _shot_pen
		_mat_resistance[at] = pen.resistance_of(material) if pen != null else 0.0
		_mat_ricochet[at] = 1 if pen != null and pen.ricochet_materials.has(String(material)) else 0
		_mat_sheet[at] = float(m.sheet_thickness.get(material, m.sheet_thickness.get(String(material), 0.0)))
	return at


static func _v(rows: PackedFloat64Array, at: int) -> Vector3:
	return Vector3(rows[at], rows[at + 1], rows[at + 2])


func _apply(rows: PackedFloat64Array, at: int, shot: GSShot, pellet: int, type: GSDamageType) -> void:
	match int(rows[at]):
		1:
			shot.impacts.append(_v(rows, at + 2))
		2:
			_apply_body(rows, at, shot, type)
		3:
			shot.penetrations.append({
				"pellet": pellet, "material": _materials[int(rows[at + 14])], "thickness": rows[at + 15],
				"cost": rows[at + 16], "entry": _v(rows, at + 2), "exit": _v(rows, at + 5),
				"entry_normal": _v(rows, at + 8), "exit_normal": _v(rows, at + 11), "sheet": rows[at + 17] != 0.0,
			})
		4:
			shot.ricochets.append({
				"pellet": pellet, "material": _materials[int(rows[at + 14])], "point": _v(rows, at + 2),
				"normal": _v(rows, at + 5), "angle": rows[at + 15], "direction": _v(rows, at + 8),
			})


## [code]GSPelletTracer._step_body[/code]'s damage, from a body row.
func _apply_body(rows: PackedFloat64Array, at: int, shot: GSShot, type: GSDamageType) -> void:
	var set_index := int(rows[at + 8])
	var box := _boxes[_box_base[set_index] + int(rows[at + 9])]
	var hit := GSHitbox.Hit.new()
	hit.point = _v(rows, at + 2)
	hit.normal = _v(rows, at + 5)
	hit.hitbox = box
	hit.group = box.effective_group()
	hit.limb = box.limb
	hit.entity = box.resolve_owner()
	var passes := int(rows[at + 12])
	var walls := int(rows[at + 13])
	var bounces := int(rows[at + 14])
	var direction := shot.pellets[int(rows[at + 1])]
	if bounces > 0:
		# The pellet's direction after its last bounce: the ricochet row just before this one says it.
		direction = _last_direction(shot, int(rows[at + 1]), direction)
	var damage := GSDamage.make(shot.attacker, _entities[set_index], shot.damage * m.config.damage_scale * rows[at + 11], type)
	damage.hit_group = hit.group
	damage.limb = hit.limb
	GSHitzone.annotate(damage, hit, direction)
	damage.context["entity"] = hit.entity
	if passes > 0:
		damage.context["penetrated"] = passes
		damage.context["wallbang"] = walls > 0
	if bounces > 0:
		damage.context["ricochet"] = bounces
	damage.point = hit.point
	damage.direction = direction
	damage.distance = rows[at + 10]
	damage.weapon_id = shot.weapon_id
	damage.tick = shot.tick
	damage.scale_by(box.damage_scale, "hitbox")
	shot.damages.append(m.resolver.resolve(damage))


func _last_direction(shot: GSShot, pellet: int, fallback: Vector3) -> Vector3:
	for i in range(shot.ricochets.size() - 1, -1, -1):
		var r: Dictionary = shot.ricochets[i]
		if int(r["pellet"]) == pellet:
			return r["direction"]
	return fallback

