extends SceneTree

## The real offline game frame of the local player's first-person weapon, in the game's own camera and viewmodel_fov (not the
## anim_review lab). For each weapon in --weapon a,b it writes screenshots/viewmodel_real_<id>.png and prints
##   VMREAL <id> gun_px=<n> arms_px=<n> ratio=<arms/gun> stretch=<max skinned edge / bind edge> torn=<triangles over the stretch cap>
## and exits 1 when a ratio or tear check fails.  Run by tools/viewmodel_real.sh on a GPU box.

const FcContent := preload("../game/fc_content.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
## Arms (hands, sleeves) may cover at most this many times the gun's pixels, and this share of the frame.
const MAX_ARMS_TO_GUN := 3.0
const MAX_ARMS_SHARE := 0.22
## A skinned triangle edge longer than this times its bind-pose length is torn (a bone that flew off).
const MAX_EDGE_STRETCH := 4.0
const MAX_TORN := 0
## At least this share of the gun's pixels must be seen in the full frame (hands covering the gun hide it).
const MIN_GUN_VISIBLE := 0.5

var client: Node = null
var failed := false


func _initialize() -> void:
	preload("../game/fc_weapon_roles.gd").ensure()
	var _scratch := FcPresentation.use_scratch_settings("viewmodel_real")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	root.add_child(client)
	_run.call_deferred()


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _run() -> void:
	DirAccess.make_dir_recursive_absolute("screenshots")
	var want: PackedStringArray = ["pistol", "marksman", "minigun"]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--weapon="):
			want = a.substr(9).split(",")
	for i in 600:
		await _wait(0.1)
		var p: Object = client.get("player")
		var g: Object = client.get("game")
		if p != null and g != null and p.is_alive() and g.match_node != null and g.match_node.state == GSMatch.State.LIVE:
			break
	await _wait(4.0)
	var me = client.get("player")
	me.health.invulnerable = true
	if want.size() == 1 and want[0] == "all":
		want = PackedStringArray()
		for d in FcContent.weapons():
			want.append(str(d.id))
	for w in want:
		var res = me.arsenal.give(StringName(w))
		if not res.ok:
			print("VMREAL ", w, " MISSING (arsenal refused it)")
			failed = true
			continue
		me.hold(int(me.arsenal.catalogue.get_def(StringName(w)).slot))
		await _wait(2.0)
		var def = me.arsenal.current_def()
		if def == null or str(def.id) != w:
			print("VMREAL ", w, " MISSING (holds ", def.id if def else "nothing", ")")
			failed = true
			continue
		await _measure(w)
	quit(1 if failed else 0)


func _frame(path: String) -> Image:
	await _wait(0.4)
	var img := root.get_texture().get_image()
	if path != "":
		img.save_png(path)
	return img


## Pixels differing from [param base] by more than a hair: what a hidden node used to draw.
func _diff_px(base: Image, img: Image) -> int:
	var n := 0
	for y in range(0, base.get_height(), 2):
		for x in range(0, base.get_width(), 2):
			var a := base.get_pixel(x, y)
			var b := img.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.06:
				n += 1
	return n * 4


func _measure(id: String) -> void:
	var full := await _frame("screenshots/viewmodel_real_%s.png" % id)
	var arms: Node3D = client.get("view_arms")
	var model: Node3D = client.get("view_model")
	var gun_vis := model.visible if model != null else true
	arms.visible = false
	model.visible = false
	var empty := await _frame("")
	arms.visible = true
	var arms_only := await _frame("")
	arms.visible = false
	model.visible = true
	var gun_only := await _frame("")
	arms.visible = true
	model.visible = gun_vis
	var arms_px := _diff_px(empty, arms_only)
	var gun_px := _diff_px(empty, gun_only)
	var ratio := float(arms_px) / maxf(float(gun_px), 1.0)
	var share := float(arms_px) / float(full.get_width() * full.get_height())
	var st := _stretch(arms)
	var vis := _visible(empty, gun_only, full)
	var bad: bool = vis < MIN_GUN_VISIBLE or ratio > MAX_ARMS_TO_GUN or share > MAX_ARMS_SHARE or st[1] > MAX_TORN
	print("VMREAL %s gun_px=%d arms_px=%d ratio=%.2f share=%.3f gun_visible=%.2f stretch=%.2f torn=%d %s" % [id, gun_px, arms_px, ratio, share, vis, st[0], st[1], "FAIL" if bad else "ok"])
	failed = failed or bad


## Share of the gun's pixels (where [param gun_only] differs from [param empty]) that [param full] still shows.
func _visible(empty: Image, gun_only: Image, full: Image) -> float:
	var gun := 0
	var seen := 0
	for y in range(0, empty.get_height(), 2):
		for x in range(0, empty.get_width(), 2):
			var g := gun_only.get_pixel(x, y)
			var e := empty.get_pixel(x, y)
			if absf(g.r - e.r) + absf(g.g - e.g) + absf(g.b - e.b) <= 0.06:
				continue
			gun += 1
			var f := full.get_pixel(x, y)
			if absf(g.r - f.r) + absf(g.g - f.g) + absf(g.b - f.b) <= 0.06:
				seen += 1
	return float(seen) / maxf(float(gun), 1.0)


## [max skinned/bind edge stretch, triangles with an edge over MAX_EDGE_STRETCH] over every skinned mesh under [param node].
func _stretch(node: Node) -> Array:
	var worst := 1.0
	var torn := 0
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		var sk: Skeleton3D = m.get_node_or_null(m.skeleton) as Skeleton3D
		if m.mesh == null or sk == null or m.skin == null:
			continue
		for s in m.mesh.get_surface_count():
			var arr := m.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx = arr[Mesh.ARRAY_INDEX]
			var bones = arr[Mesh.ARRAY_BONES]
			var weights = arr[Mesh.ARRAY_WEIGHTS]
			if idx == null or bones == null or weights == null:
				continue
			var per: int = bones.size() / verts.size()
			var posed := PackedVector3Array()
			posed.resize(verts.size())
			for v in verts.size():
				var p := Vector3.ZERO
				for k in per:
					var w: float = weights[v * per + k]
					if w <= 0.0:
						continue
					var bi: int = bones[v * per + k]
					var bone_idx := m.skin.get_bind_bone(bi)
					if bone_idx < 0:
						bone_idx = sk.find_bone(m.skin.get_bind_name(bi))
					p += w * ((sk.get_bone_global_pose(bone_idx) * m.skin.get_bind_pose(bi)) * verts[v])
				posed[v] = p
			for t in range(0, idx.size() - 2, 3):
				for e in 3:
					var i0: int = idx[t + e]
					var i1: int = idx[t + (e + 1) % 3]
					var bind := verts[i0].distance_to(verts[i1])
					if bind < 0.002:
						continue
					var r := posed[i0].distance_to(posed[i1]) / bind
					worst = maxf(worst, r)
					if r > MAX_EDGE_STRETCH:
						torn += 1
						break
	return [worst, torn]
