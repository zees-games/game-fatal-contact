extends SceneTree

## The real offline frame of the local first-person weapon in the game's camera and viewmodel_fov (not anim_review). Per
## --weapon a,b: screenshots/viewmodel_real_<id>.png and a `VMREAL <id> gun_px arms_px ratio stretch torn` line; exit 1 when
## a ratio or tear check fails. Run by tools/viewmodel_real.sh on a GPU box.

const FcContent := preload("../game/fc_content.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
## Arms (hands, sleeves) may cover at most this many times the gun's pixels, and this share of the frame.
const MAX_ARMS_TO_GUN := 3.0
const MAX_ARMS_SHARE := 0.22
## A skinned triangle edge longer than this times its bind-pose length is torn (a bone that flew off).
const MAX_EDGE_STRETCH := 4.0
const MAX_TORN := 0
## Posed triangles the camera's near plane cuts open (a sleeve through the eye shows as a torn ribbon) and posed triangles squashed flat (area under FLAT_AREA of the bind area: a sheet).
const MAX_CUT := 60
## flat counts every bone the arms fold to 0.001 on purpose (about 1100 on every weapon): printed, not gated, until the hidden bones are told apart.
const MAX_FLAT := 100000
const FLAT_AREA := 0.02
## At least this share of the gun's pixels must be seen in the full frame (hands covering the gun hide it).
const MIN_GUN_VISIBLE := 0.08
## The gun's share of the frame: above it the model fills the screen (bullpup drew 31%).
const MAX_GUN_FRAC := 0.15
## Pocket-size items (pistol, knife, grenades) are legitimately dwarfed by the sleeves; the arms/gun ratio is judged only above this many gun pixels, below it the arms share and a floor on the gun gate.
const SMALL_GUN_PX := 30000
const MIN_GUN_PX := 3000
## Frames averaged per weapon: one frame's pixel counts swing 3-5x with the idle sway and the draw settling; the world is frozen inside a sample so the diffs are exact.
const SAMPLES := 3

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


var _debug_pose := false


## The name of the bone that weighs most on vertex [param v] (for a VMTORN line).
func _top_bone(m: MeshInstance3D, sk: Skeleton3D, bones, weights, per: int, v: int) -> String:
	var best := -1
	var bw := 0.0
	for k in per:
		if weights[v * per + k] > bw:
			bw = weights[v * per + k]
			best = bones[v * per + k]
	return m.skin.get_bind_name(best) if best >= 0 and m.skin.get_bind_name(best) != &"" else (sk.get_bone_name(m.skin.get_bind_bone(best)) if best >= 0 else "?")


func _run() -> void:
	DirAccess.make_dir_recursive_absolute("screenshots")
	var want: PackedStringArray = ["pistol", "marksman", "minigun"]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--weapon="):
			want = a.substr(9).split(",")
		elif a == "--debug-pose":
			preload("../game/fc_view_arms.gd").debug_pose = true
			_debug_pose = true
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


## Pixels differing from [param base] by more than a hair: what a hidden node drew.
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
	var gun_sum := 0
	var arms_sum := 0
	var vis_sum := 0.0
	var worst := 1.0
	var torn := 0
	var cut := 0
	var flat := 0
	var spread := PackedInt32Array()
	for i in SAMPLES:
		var r := await _sample("screenshots/viewmodel_real_%s.png" % id if i == SAMPLES - 1 else "")
		gun_sum += r[0]
		arms_sum += r[1]
		vis_sum += r[2]
		spread.append(r[1])
		worst = maxf(worst, r[3])
		torn = maxi(torn, r[4])
		cut = maxi(cut, r[5])
		flat = maxi(flat, r[6])
	var gun_px := gun_sum / SAMPLES
	var arms_px := arms_sum / SAMPLES
	var vis := vis_sum / SAMPLES
	var ratio := float(arms_px) / maxf(float(gun_px), 1.0)
	var share := float(arms_px) / float(root.size.x * root.size.y)
	var frac := float(gun_px) / maxf(float(get_root().size.x * get_root().size.y), 1.0)
	var small := gun_px < SMALL_GUN_PX
	var bad: bool = vis < MIN_GUN_VISIBLE or gun_px < MIN_GUN_PX or frac > MAX_GUN_FRAC or (ratio > MAX_ARMS_TO_GUN and not small) or share > MAX_ARMS_SHARE or torn > MAX_TORN or cut > MAX_CUT or flat > MAX_FLAT
	print("VMREAL %s gun_px=%d arms_px=%d ratio=%.2f share=%.3f gun_visible=%.2f gun_frac=%.3f stretch=%.2f torn=%d cut=%d flat=%d (mean of %d frames, arms_px %s) %s" % [id, gun_px, arms_px, ratio, share, vis, frac, worst, torn, cut, flat, SAMPLES, str(spread), "FAIL" if bad else "ok"])
	failed = failed or bad
	_print_pose(id)


## A `VMPOSE <id>` line: on screen (px) where each wrist is against where it was sent (grip, support), each elbow, and the worst wrist miss (m).
func _print_pose(id: String) -> void:
	var view_arms: Node = client.get("view_arms")
	var rig: Node = view_arms.get(&"arms") if view_arms != null else null
	var grip: Object = view_arms.get(&"_grip") if view_arms != null else null
	if rig == null or grip == null:
		print("VMPOSE ", id, " no rig")
		return
	var cam := root.get_camera_3d()
	var at := func(w: Vector3) -> String:
		var p := cam.unproject_position(w)
		return "(%d,%d)" % [p.x, p.y]
	var out := "VMPOSE %s err=%.3f grip=%s support=%s" % [id, float(rig.call(&"hand_error", grip)), at.call(grip.call(&"grip_world")), at.call(grip.call(&"support_world")) if grip.call(&"is_two_hand") else "-"]
	for sk in rig.find_children("*", "Skeleton3D", true, false):
		var k := sk as Skeleton3D
		for b in ["Middle1.R", "LowerArm.R", "UpperArm.R", "Middle1.L", "LowerArm.L", "UpperArm.L"]:
			var i := k.find_bone(b)
			if i >= 0:
				out += " %s=%s" % [b, at.call(k.global_transform * k.get_bone_global_pose(i).origin)]
		break
	print(out)


## One frame set: [gun_px, arms_px, gun_visible, stretch, torn, cut, flat]. A non-empty [param path] saves the full frame.
func _sample(path: String) -> Array:
	## Let the sway and bob move on between samples, then freeze the world for the four captures so only the hidden nodes differ.
	await _wait(0.5)
	paused = true
	var full := await _frame(path)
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
	paused = false
	var st := _stretch(arms)
	return [_diff_px(empty, gun_only), _diff_px(empty, arms_only), _visible(empty, gun_only, full), st[0], st[1], st[2], st[3]]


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


## [max skinned/bind edge stretch, triangles with an edge over MAX_EDGE_STRETCH, triangles cut by the near plane, flat triangles] over every skinned mesh under [param node].
func _stretch(node: Node) -> Array:
	var worst := 1.0
	var torn := 0
	var cut := 0
	var flat := 0
	var cam := node.get_viewport().get_camera_3d()
	var to_cam := cam.global_transform.affine_inverse()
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
			var seen := PackedFloat32Array()
			seen.resize(verts.size())
			for v in verts.size():
				seen[v] = (to_cam * (sk.global_transform * posed[v])).z
			for t in range(0, idx.size() - 2, 3):
				var z0: float = seen[idx[t]]
				var z1: float = seen[idx[t + 1]]
				var z2: float = seen[idx[t + 2]]
				var lim := -cam.near
				if (z0 > lim or z1 > lim or z2 > lim) and (z0 < lim or z1 < lim or z2 < lim):
					cut += 1
				var bind_area := (verts[idx[t + 1]] - verts[idx[t]]).cross(verts[idx[t + 2]] - verts[idx[t]]).length()
				var posed_area := (posed[idx[t + 1]] - posed[idx[t]]).cross(posed[idx[t + 2]] - posed[idx[t]]).length()
				if bind_area > 0.00005 and posed_area < bind_area * FLAT_AREA:
					flat += 1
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
						if _debug_pose:
							print("VMTORN %s r=%.2f bones %s / %s" % [m.name, r, _top_bone(m, sk, bones, weights, per, i0), _top_bone(m, sk, bones, weights, per, i1)])
						break
	return [worst, torn, cut, flat]
