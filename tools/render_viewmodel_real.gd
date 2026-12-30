extends SceneTree

## The real offline frame of the local first-person weapon in the game's camera and viewmodel_fov (not anim_review). Per --weapon a,b:
## screenshots/viewmodel_real_<id>.png and a `VMREAL <id> gun_px arms_px ratio stretch torn` line; exit 1 when a ratio or tear check fails. Run by
## tools/viewmodel_real.sh on a GPU box.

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
## Scoped families aimed in by default: marksman, sniper and the scoped rifle.
const SCOPED: PackedStringArray = ["marksman", "sniper", "charge_rifle"]
## The lower-centre box under the scope (fractions of the frame) and the most of it the view model may cover while scoped.
const SCOPED_BOX := Rect2(0.3, 0.58, 0.4, 0.42)
const MIN_SCOPED_COVER := 0.10
## Seconds the aim may take to bring the scope up.
const SCOPE_UP_SEC := 6.0

var client: Node = null
var failed := false


func _initialize() -> void:
	preload("../game/fc_weapon_roles.gd").ensure()
	var _scratch := FcPresentation.use_scratch_settings("viewmodel_real")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	# No bots: one killed the player before the shots and every frame was the kill view (shotgun).
	client.set("offline_bots", 0)
	root.add_child(client)
	_run.call_deferred()


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


var _debug_pose := false
## Near-plane cuts off the view rectangle in the last sample (never drawn; printed so a changed count is seen).
var _cut_off := 0
## --cycle: after the measure, a bolt or pump gun is also shot at points through its cycle
## (screenshots/viewmodel_real_<id>_cycle_<ms>.png), each with a VMPOSE line.
var _cycle_shots := false
## Seconds after the shot the --cycle frames are taken at, on the sniper's 45 rpm gap (1.33 s).
const CYCLE_AT := [0.05, 0.15, 0.25, 0.35, 0.45, 0.55, 0.65, 0.75, 0.85, 0.95, 1.05, 1.15]
## --wall: after the measure, a wall is stood square in front of the eye at each of these distances (m) and, turned 35 degrees, at the
## middle one (screenshots/viewmodel_real_<id>_wall_<cm>[_angled].png, each with a VMPOSE line): a long gun pushed back by a wall.
var _wall_shots := false
## --flash: after the measure, one shot is fired through the rig and frames are taken [constant FLASH_FRAMES] process steps after it
## (screenshots/viewmodel_real_<id>_flash_<n>.png), each with a `VMFLASH <id>` line: the frame's mean light and its near-white
## pixels against the frame before the shot (the flash's size, and how far its light washes the gun).
var _flash_shots := false
const FLASH_FRAMES := [1, 2, 4]
const WALL_AT := [1.2, 0.9, 0.7, 0.5, 0.35]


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
	var scoped := SCOPED
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--weapon="):
			want = a.substr(9).split(",")
		elif a == "--debug-pose":
			preload("../game/fc_view_arms.gd").debug_pose = true
			_debug_pose = true
		elif a == "--cycle":
			_cycle_shots = true
		elif a == "--wall":
			_wall_shots = true
		elif a == "--flash":
			_flash_shots = true
		elif a.begins_with("--scoped="):
			scoped = a.substr(9).split(",", false)
		elif a.begins_with("--scope-body="):
			preload("../game/fc_scope_body.gd").body = a.substr(13).to_int() != 0
	for i in 600:
		await _wait(0.1)
		var p: Object = client.get("player")
		var g: Object = client.get("game")
		if p != null and g != null and p.is_alive() and g.match_node != null and g.match_node.state == GSMatch.State.LIVE:
			break
	# Invulnerable before the settle wait: a bot killed the player inside those 4 s and every frame was the kill view (shotgun).
	var me = client.get("player")
	if me != null:
		me.health.invulnerable = true
	await _wait(4.0)
	me = client.get("player")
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
	for w in scoped:
		await _measure_scoped(me, w)
	quit(1 if failed else 0)


## Aims [param id] in until its scope is up, freezes, and counts what the view model draws in [constant SCOPED_BOX].
func _measure_scoped(me: Object, id: String) -> void:
	var res = me.arsenal.give(StringName(id))
	if not res.ok:
		print("VMSCOPE ", id, " MISSING (arsenal refused it)")
		failed = true
		return
	me.hold(int(me.arsenal.catalogue.get_def(StringName(id)).slot))
	await _wait(2.0)
	var model: Node3D = client.get("view_model")
	var def = me.arsenal.current_def()
	if def == null or str(def.id) != id or model == null:
		print("VMSCOPE ", id, " MISSING (holds ", def.id if def else "nothing", ")")
		failed = true
		return
	if not model.call(&"has_scope"):
		print("VMSCOPE ", id, " MISSING (no scope on this weapon)")
		failed = true
		return
	Input.action_press(&"arena_aim")
	var t := 0.0
	while t < SCOPE_UP_SEC and not (model.call(&"is_scoped") and float(model.call(&"aim_fraction")) >= 0.999):
		await _wait(0.1)
		t += 0.1
	await _wait(0.8)
	var up: bool = model.call(&"is_scoped")
	paused = true
	var full := await _frame("screenshots/viewmodel_scoped_%s.png" % id)
	var arms: Node3D = client.get("view_arms")
	var arms_vis := arms.visible if arms != null else false
	var gun_vis := model.visible
	if arms != null:
		arms.visible = false
	model.visible = false
	var empty := await _frame("")
	if arms != null:
		arms.visible = arms_vis
	model.visible = gun_vis
	paused = false
	Input.action_release(&"arena_aim")
	var w := full.get_width()
	var h := full.get_height()
	var box := Rect2i(int(SCOPED_BOX.position.x * w), int(SCOPED_BOX.position.y * h), int(SCOPED_BOX.size.x * w), int(SCOPED_BOX.size.y * h))
	var n := 0
	var all := 0
	for y in range(box.position.y, box.end.y, 2):
		for x in range(box.position.x, box.end.x, 2):
			all += 1
			var a := empty.get_pixel(x, y)
			var b := full.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.06:
				n += 1
	var cover := float(n) / maxf(float(all), 1.0)
	var bad := not up or cover < MIN_SCOPED_COVER
	print("VMSCOPE %s cover=%.3f min=%.3f scoped=%s scope_body=%s lower-centre box %s %s" % [id, cover, MIN_SCOPED_COVER, up, model.get(&"scope_body"), str(box), "FAIL" if bad else "ok"])
	failed = failed or bad
	await _wait(1.0)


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
	print("VMREAL %s gun_px=%d arms_px=%d ratio=%.2f share=%.3f gun_visible=%.2f gun_frac=%.3f stretch=%.2f torn=%d cut=%d cut_off=%d flat=%d (mean of %d frames, arms_px %s) %s" % [id, gun_px, arms_px, ratio, share, vis, frac, worst, torn, cut, _cut_off, flat, SAMPLES, str(spread), "FAIL" if bad else "ok"])
	failed = failed or bad
	_print_pose(id)
	if _debug_pose:
		_print_plugs(id, client.get("view_model"))
	if _cycle_shots:
		await _cycle(id)
	if _wall_shots:
		await _walls(id)
	if _flash_shots:
		await _flash(id)


## Frames with a wall in front of the eye: square at each [constant WALL_AT] distance, then turned at the middle one.
func _walls(id: String) -> void:
	var cam := root.get_camera_3d()
	if cam == null:
		return
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 4.0, 0.1)
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = box.size
	mesh.mesh = bm
	body.add_child(mesh)
	root.add_child(body)
	var shots: Array = []
	for d in WALL_AT:
		shots.append([float(d), 0.0, ""])
	shots.append([float(WALL_AT[2]), 35.0, "_angled"])
	for s in shots:
		var eye := cam.global_transform
		var face := Basis(Vector3.UP, eye.basis.get_euler().y + deg_to_rad(float(s[1])))
		body.global_transform = Transform3D(face, eye.origin - eye.basis.z * float(s[0]) - face.z * 0.05)
		await _wait(0.8)
		paused = true
		await _frame("screenshots/viewmodel_real_%s_wall_%03d%s.png" % [id, int(float(s[0]) * 100.0), s[2]])
		_print_pose("%s@wall%.2f%s" % [id, float(s[0]), s[2]])
		paused = false
	body.queue_free()
	await _wait(0.8)


## Mean luma and the share of near-white pixels (luma over 0.9) of [param img], every fourth pixel.
func _light(img: Image) -> Vector2:
	var sum := 0.0
	var white := 0
	var n := 0
	for y in range(0, img.get_height(), 4):
		for x in range(0, img.get_width(), 4):
			var l := img.get_pixel(x, y).get_luminance()
			sum += l
			white += 1 if l > 0.9 else 0
			n += 1
	return Vector2(sum / maxf(n, 1.0), float(white) / maxf(n, 1.0))


## One shot through the rig, frozen [constant FLASH_FRAMES] process steps after it.
func _flash(id: String) -> void:
	var me: Object = client.get("player")
	var rig: Object = me.get("weapons") if me != null else null
	if rig == null or not (rig.has_method(&"_record_use") or ClassDB.class_exists(&"GSSimRigHooks")):
		print("VMFLASH ", id, " no rig")
		return
	paused = true
	var before := _light(await _frame("screenshots/viewmodel_real_%s_flash_0.png" % id))
	paused = false
	for n: int in FLASH_FRAMES:
		await _wait(1.0)
		var shot := GSWeaponOutcome.of(GSWeaponOutcome.KIND_SHOT)
		shot.used = true
		if rig.has_method(&"_record_use"):
			rig.call(&"_record_use", shot)
		else:
			ClassDB.class_call_static(&"GSSimRigHooks", &"record_use", rig, shot)
		for _i in n:
			await process_frame
		paused = true
		var at := _light(await _frame("screenshots/viewmodel_real_%s_flash_%d.png" % [id, n]))
		paused = false
		print("VMFLASH %s frame=%d luma=%.3f (before %.3f) white=%.4f (before %.4f)" % [id, n, at.x, before.x, at.y, before.y])


## Frames through the gun's cycle, each frozen after one process step at its time (the cycle advances with the frame's delta).
func _cycle(id: String) -> void:
	var model: Node = client.get("view_model")
	if model == null or not (model.get(&"_cycle_t") is float):
		return
	for t in CYCLE_AT:
		model.call(&"_start_cycle", 60.0 / 45.0)
		if float(model.get(&"_cycle_t")) < 0.0:
			print("VMCYCLE ", id, " no cycle")
			return
		model.set(&"_cycle_t", float(t))
		await process_frame
		await process_frame
		paused = true
		await _frame("screenshots/viewmodel_real_%s_cycle_%04d.png" % [id, int(t * 1000.0)])
		_print_pose("%s@%.2f" % [id, t])
		paused = false
	model.call(&"_end_cycle")


## A `VMPOSE <id>` line: on screen (px) where each wrist is against where it was sent (grip, support), each elbow, and the worst wrist miss (m).
## The parts of the gun only the hip draws (the filling of its sight hole, the split stock), one VMPLUG line each, under --debug-pose.
func _print_plugs(id: String, model: Node) -> void:
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var part := node as MeshInstance3D
		var cut := part.mesh != null and part.mesh.has_meta(&"aw_cut_source")
		if cut or part.name == &"sight_plug":
			var box := part.mesh.get_aabb() if part.mesh != null else AABB()
			print("VMPLUG %s %s/%s cut=%s shown=%s clear=%.2f layers=%d box=%s" % [id, part.get_parent().name, part.name, cut, part.is_visible_in_tree(), part.transparency, part.layers, box])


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
	var cut_off := 0
	var flat := 0
	var undrawn := 0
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
			var palm_param = m.get_instance_shader_parameter(&"palm_from")
			var palm_from: float = float(palm_param) if palm_param != null else 0.0
			var rest: PackedFloat32Array = arr[Mesh.ARRAY_CUSTOM0] if arr[Mesh.ARRAY_CUSTOM0] is PackedFloat32Array else PackedFloat32Array()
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
			var cuts := _near_cuts(cam, to_cam * sk.global_transform, posed, idx)
			cut += cuts.x
			cut_off += cuts.y
			for t in range(0, idx.size() - 2, 3):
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
					# An edge the arms' material never draws (the kit's palm under real hands, GSPlayerViewArms' palm_from):
					# its fingers shrink to the wrist, so its skin folds, and it was counted torn though no pixel of it shows.
					if palm_from > 0.0 and rest.size() >= verts.size() * 4 and absf(rest[i0 * 4]) > palm_from and absf(rest[i1 * 4]) > palm_from and rest[i0 * 4 + 3] < 1.5 and rest[i1 * 4 + 3] < 1.5:
						undrawn += 1
						continue
					var r := posed[i0].distance_to(posed[i1]) / bind
					worst = maxf(worst, r)
					if r > MAX_EDGE_STRETCH:
						torn += 1
						if _debug_pose:
							print("VMTORN %s r=%.2f bones %s / %s" % [m.name, r, _top_bone(m, sk, bones, weights, per, i0), _top_bone(m, sk, bones, weights, per, i1)])
						break
	if _debug_pose:
		print("VMUNDRAWN %d edges past palm_from skipped" % undrawn)
	_cut_off = cut_off
	return [worst, torn, cut, flat]


## [triangles the near plane cuts inside the view rectangle, cut off it] for [param posed] vertices ([param to_eye] takes them to camera space).
## Only a crossing inside the rectangle opens on screen: the sleeve behind and below the eye always crosses the near plane
func _near_cuts(cam: Camera3D, to_eye: Transform3D, posed: PackedVector3Array, idx: Variant) -> Vector2i:
	var eye := PackedVector3Array()
	eye.resize(posed.size())
	for v in posed.size():
		eye[v] = to_eye * posed[v]
	var lim := -cam.near
	var out := Vector2i.ZERO
	for t in range(0, idx.size() - 2, 3):
		var z0: float = eye[idx[t]].z
		var z1: float = eye[idx[t + 1]].z
		var z2: float = eye[idx[t + 2]].z
		if (z0 > lim or z1 > lim or z2 > lim) and (z0 < lim or z1 < lim or z2 < lim):
			if _cut_on_screen(cam, eye[idx[t]], eye[idx[t + 1]], eye[idx[t + 2]], lim):
				out.x += 1
			else:
				out.y += 1
	return out


## Whether the near plane (camera-space z = [param lim]) crosses the triangle [param a] [param b] [param c] inside the view rectangle.
func _cut_on_screen(cam: Camera3D, a: Vector3, b: Vector3, c: Vector3, lim: float) -> bool:
	var rect := Rect2(Vector2.ZERO, Vector2(cam.get_viewport().get_visible_rect().size))
	for e in [[a, b], [b, c], [c, a]]:
		var p: Vector3 = e[0]
		var q: Vector3 = e[1]
		if (p.z > lim) == (q.z > lim):
			continue
		var at := p.lerp(q, (lim - p.z) / (q.z - p.z))
		if rect.has_point(cam.unproject_position(cam.global_transform * at)):
			return true
	return false


