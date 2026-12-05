## Draw cuts for the crowd's small meshes (nightly perf-fc-render-prop-lead): a held gun's parts, a pooled effect quad, a
## small shadow caster. One sweep over the tree applies them, [method revert] puts every touched node back, so a bench
## can toggle them on the same frozen frame and compare pixels. Each cut is a number (0 = off) so it is a cvar too.
## The sweep is cold (a tree walk); the cuts themselves cost nothing per frame.
extends RefCounted

const OFF := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## r_cut_gun_range: metres past which a held gun's meshes (and their shadows) are not drawn; 0 never.
static var gun_range := 0.0
## r_cut_small_shadow: a mesh whose longest side is under this many metres casts no shadow; 0 never.
static var small_shadow := 0.0
## r_cut_idle_quads: 1 hides a pooled effect quad that is back in its pool but still visible.
static var idle_quads := false

## Instance id to [cast_shadow, visibility_range_end, visible] before the first cut.
static var _saved := {}


static func active() -> bool:
	return gun_range > 0.0 or small_shadow > 0.0 or idle_quads


## Sets every cut over [param root]; what a previous call changed is put back first. Returns counts for the log.
static func apply(root: Node) -> Dictionary:
	revert()
	var out := {"gun_range": 0, "small_shadow": 0, "idle_quads": 0, "quads_busy": 0, "quads_idle_visible": 0}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c: Node in n.get_children(true):
			stack.append(c)
		if n is MeshInstance3D:
			_cut(n as MeshInstance3D, out)
	return out


static func _cut(m: MeshInstance3D, out: Dictionary) -> void:
	if m.mesh == null:
		return
	var owner_kind := _owner_kind(m)
	if gun_range > 0.0 and owner_kind == "aw_world_model" and m.visibility_range_end == 0.0:
		_save(m)
		m.visibility_range_end = gun_range
		out["gun_range"] += 1
	if small_shadow > 0.0 and m.cast_shadow != OFF and owner_kind != "":
		var box := m.mesh.get_aabb().size
		var b := m.global_transform.basis
		var size := maxf(box.x * b.x.length(), maxf(box.y * b.y.length(), box.z * b.z.length()))
		if size < small_shadow:
			_save(m)
			m.cast_shadow = OFF
			out["small_shadow"] += 1
	if owner_kind == "aw_shared_mesh_pool" and m.visible:
		var pool := m.get_parent()
		var free: Variant = pool.get(&"_free")
		if free is Array and (free as Array).has(m):
			out["quads_idle_visible"] += 1
			if idle_quads:
				_save(m)
				m.visible = false
				out["idle_quads"] += 1
		else:
			out["quads_busy"] += 1


static func _owner_kind(m: Node) -> String:
	var up: Node = m.get_parent()
	while up != null:
		var script := up.get_script() as Script
		if script != null and not script.resource_path.is_empty():
			return script.resource_path.get_file().get_basename()
		up = up.get_parent()
	return ""


static func _save(m: MeshInstance3D) -> void:
	if not _saved.has(m.get_instance_id()):
		_saved[m.get_instance_id()] = [m.cast_shadow, m.visibility_range_end, m.visible]


## Puts back every node [method apply] changed (the ones still alive).
static func revert() -> void:
	for id: int in _saved:
		var m := instance_from_id(id) as MeshInstance3D
		if m != null:
			var was: Array = _saved[id]
			m.cast_shadow = was[0]
			m.visibility_range_end = was[1]
			m.visible = was[2]
	_saved.clear()


static func add_vars(local: GSConsoleLocal) -> void:
	local.add_var(&"r_cut_gun_range", "Metres past which a player's held gun is not drawn (0 never). Takes effect at the next sweep.",
		func() -> Variant: return gun_range,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "r_cut_gun_range takes metres, 0 or more")
			gun_range = text.to_float()
			return GSResult.success(gun_range)
	)
	local.add_var(&"r_cut_small_shadow", "Longest side in metres under which a mesh casts no shadow (0 never).",
		func() -> Variant: return small_shadow,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "r_cut_small_shadow takes metres, 0 or more")
			small_shadow = text.to_float()
			return GSResult.success(small_shadow)
	)
	local.add_var(&"r_cut_idle_quads", "1 hides a pooled effect quad that is idle but still visible.",
		func() -> Variant: return 1 if idle_quads else 0,
		func(v: Variant) -> Variant:
			idle_quads = str(v).strip_edges() != "0"
			return GSResult.success(1 if idle_quads else 0)
	)
