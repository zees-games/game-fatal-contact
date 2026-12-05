extends "weapon_lab.gd"

## The animation review: the weapon lab's first-person clips, plus two outside views of your own body (behind-right, and an opponent's view from in front) and numeric glitch metrics per frame, judged
## per clip. See docs/anim-review.md; run through tools/anim_review.sh. The avatar_* clips (walk, strafe, run, crouch, jump) move the player with the weapon held, for the body's locomotion. Per clip
## it prints an `ANIMREVIEW {json}` verdict line and an `ANIMFRAMES {json}` line with every frame's numbers (both travel on stdout, since a GPU box only sends PNGs back).

const Solid := preload("anim_review_solid.gd")
const FcAttach := preload("../game/fc_attach.gd")
const ClipRules := preload("fc_clip_rules.gd")
const ModelChecks := preload("fc_view_model_checks.gd")

## Your own body draws only in the third-person view; the arms only in the first-person one.
const BODY_LAYER := 1 << 18
const ARMS_LAYER := 1 << 17
const VIEW_LAYER := 1 << 19
## The canvas layer bit the scope overlay is drawn on in the first-person frames (see _hide_ui).
const SCOPE_CANVAS := 1 << 19
const ARM_BONES: PackedStringArray = ["UpperArm.R", "LowerArm.R", "Middle1.R", "UpperArm.L", "LowerArm.L", "Middle1.L"]
## Failure limits (pop_m 0.06 per 30 fps frame is 1.8 m/s of a part: a quick draw, aim-out or mag grab moves a hand 1.2-1.5 m/s and sat on the old 0.04 limit; a real pop is 0.1-0.3 m in a frame). Distances in metres, angles in degrees; steps and frame counts are per frame at 30 fps and _limit scales them.
const LIMITS := {"detach_m": 0.06, "intersect_m": 0.03, "near_cut_m": 0.005, "pop_m": 0.06, "pop_deg": 25.0,
	"pop_ratio": 3.0, "kick_m": 0.09, "wrong_hand_frames": 2, "hidden_frames": 3, "tpose_frames": 1,
	"muzzle_behind_m": 0.10, "muzzle_ahead_m": 0.10, "muzzle_off_m": 0.03, "hold_far_m": 1.0,
	# Model checks (docs/anim-review.md, "Model checks"; footage review theme D): the off-hand's gap to the gun, the hip gun's
	# across-over-depth ratio and screen share, a part's gap to the rest of the gun, a second gun-sized mesh's share of the gun.
	"support_off_m": 0.03, "across_ratio": 1.5, "screen_share": 0.5, "float_gap_m": 0.02, "extra_len": 0.5}
## Per-frame steps (a velocity) shrink at a higher fps; a frame count (a duration) grows. A kick is one impulse at any fps.
const PER_STEP: PackedStringArray = ["pop_m", "pop_deg"]
const PER_COUNT: PackedStringArray = ["wrong_hand_frames", "hidden_frames"]
## The keys each avatar clip holds. FC's plain forward is its run (5.74 m/s, the run clip), so the walk clip holds Walk too:
## without it the clip named a walk showed a run, and the judge read the gait as a sprint on a walk (SWAT judge).
const AVATAR_ANIMS := {"avatar_walk": [&"gs_fps_forward", &"gs_fps_walk"], "avatar_strafe": [&"gs_fps_left"],
	"avatar_run": [&"gs_fps_forward", &"gs_fps_sprint"], "avatar_crouch": [&"gs_fps_crouch"],
	"avatar_crouch_walk": [&"gs_fps_forward", &"gs_fps_crouch"], "avatar_jump": [&"gs_fps_jump"]}
## Hand pose kinds with no barrel: a knife, fists or a grenade has no muzzle to judge in its fire clip.
const NO_MUZZLE: Array[StringName] = [&"knife", &"fists", &"grenade"]

## The behind-right and opponent cameras, shared with every game (gs-game docs/visual-qa.md).
var _views: GSGameVisualQaViews = null
var _frames: Array[Dictionary] = []
var _isect_part := ""
var _body_metrics := GSClipMetrics.new()
var _clip_key := ""
## --fit optic=holo,muzzle=suppressor: the attachments every reviewed gun wears for every clip (it must offer them).
var _fits := ""
## ModelChecks.model_facts per built weapon (instance id): they do not change over a clip.
var _model_facts := {}


## --list prints the scene matrix plan (gs-game docs/visual-qa.md, Scene matrix) and quits without loading the game: one
## `VISUALQA_PLAN` row per weapon and clip this review would capture, `fp_<clip>` for the first-person frames and `tp_<clip>`
## for the outside views of the same clip, after the same n/a rules as a capture ([method _skip_reason]).
func _initialize() -> void:
	if OS.get_cmdline_user_args().has("--list"):
		_list_plan.call_deferred()
		return
	super._initialize()


func _list_plan() -> void:
	preload("../game/fc_weapon_roles.gd").ensure()
	var args := OS.get_cmdline_user_args()
	var table: Dictionary = AwWeaponCatalogue.table()
	var ids := ClipRules.weapon_ids()
	var only := _arg(args, "--only", "")
	if only != "":
		ids.assign(only.split(","))
	var anims: PackedStringArray = ALL_ANIMS
	var anim_arg := _arg(args, "--anims", "")
	if anim_arg != "":
		anims = anim_arg.split(",")
	var pairs: Array[PackedStringArray] = []
	for id_s in ids:
		var def: GSWeaponDef = table.get(StringName(id_s))
		if def == null:
			print("ANIMREVIEW " + JSON.stringify({"weapon": id_s, "status": "skip", "why": "unknown weapon"}))
			continue
		for a in anims:
			var why := _skip_reason(a, StringName(id_s), def)
			if why != "":
				print("ANIMREVIEW " + JSON.stringify({"weapon": id_s, "anim": a, "status": "n/a", "why": why}))
				continue
			pairs.append(PackedStringArray([id_s, "fp_" + a]))
			pairs.append(PackedStringArray([id_s, "tp_" + a]))
	for line in GSGameVisualQaCapture.plan_lines("res://tools/anim_review.gd", pairs):
		print(line)
	print("VISUALQA_DONE %d planned" % pairs.size())
	quit(0 if not pairs.is_empty() else 2)


## Why weapon [param id] has no clip [param a] ("" when it has one): fc_clip_rules.gd, read from the catalogue and the art
## table alone, so the --list plan and a capture agree on what is reviewed.
func _skip_reason(a: String, id: StringName, def: GSWeaponDef) -> String:
	return ClipRules.skip_reason(a, id, def)


## --team red|blue (or a team id) plays team deathmatch on that side, so the body and the arms are the side's team
## body (game/fc_team_bodies.gd); without it the lab is the free-for-all and the player's own look.
func _before_lab(args: PackedStringArray) -> void:
	_fits = _arg(args, "--fit", "")
	var asked := _arg(args, "--team", "")
	if asked == "":
		return
	var team := 1 if asked == "red" else (2 if asked == "blue" else int(asked))
	var changed: GSResult = await client.call(&"change_from_menu", &"mode:tdm")
	if not changed.ok:
		push_error("anim_review: no team deathmatch: %s" % changed.error)
		return
	await _wait(2.0)
	var game: Object = client.get("game")
	var me = client.get("player")
	var moved: GSResult = game.get(&"match_node").switch_team(str(me.player_id), team, int(game.get(&"_tick")))
	me.team = int(game.call(&"team_of", me.player_id))
	print("ANIMREVIEW team %s: on team %d (%s)" % [asked, me.team, "ok" if moved.ok else moved.error])


func _build_lab() -> void:
	super._build_lab()
	_views = GSGameVisualQaViews.new()
	_views.cull_mask = 0xFFFFF & ~VIEW_LAYER & ~ARMS_LAYER
	_views.setup(root, root.world_3d, (client.get("player").camera as Camera3D).environment)
	# Every drawn frame, not only the saved ones: the body's hold and the held gun then run from the lab's start, as an
	# opponent's client steps them, so a clip does not open on the figure still blending in from no hold.
	RenderingServer.frame_pre_draw.connect(_stage_between)
	# With your own body off the client draws the figure whole and only hides it, which the staging undoes before the draw.
	var presentation = client.get("presentation")
	if presentation != null and presentation.settings != null:
		var _off: Variant = presentation.settings.set_value(GSOwnBodySetting.KEY, false)


## The lab's UI off as the weapon lab has it, but for the HUD's scope overlay: through a scope the lens is the sight picture
## a player aims with, so an ADS clip without it shows only the outside of the scope tube. Only the overlay (and the HUD
## control it sits under, which draws nothing itself) is on SCOPE_CANVAS, the one canvas layer the window draws.
func _hide_ui() -> void:
	super._hide_ui()
	var hud := client.get_node_or_null("Hud") as CanvasItem
	var scope := hud.get(&"scope") as CanvasItem if hud != null else null
	if scope == null:
		return
	hud.visible = true
	hud.visibility_layer = SCOPE_CANVAS
	scope.visibility_layer = SCOPE_CANVAS
	root.canvas_cull_mask = SCOPE_CANVAS


## A limit at the run's fps (see PER_STEP and PER_COUNT).
func _limit(key: String) -> float:
	var v := float(LIMITS[key])
	if key in PER_STEP:
		return v * 30.0 / float(fps)
	if key in PER_COUNT:
		return v * float(fps) / 30.0
	return v


func _save_frame(d: String, i: int, vp: Viewport = null) -> void:
	if vp != null or _views == null:
		await super._save_frame(d, i, vp)
		return
	if i == 0:
		_frames.clear()
		_body_metrics = GSClipMetrics.new()
		# The outside views draw one frame behind a clip's first staging (the last clip's gun, or the camera inside a wall):
		# one staged draw before frame 0 is saved.
		await RenderingServer.frame_pre_draw
		_stage_views()
		await RenderingServer.frame_post_draw
	# Staged after every _process (the client re-hides your body each frame) and just before this frame draws.
	await RenderingServer.frame_pre_draw
	_stage_views()
	_frames.append(_sample(float(i) / float(fps)))
	await RenderingServer.frame_post_draw
	var saved := _views.save(d, i, root.get_viewport())
	if not saved.ok:
		printerr("anim_review: %s" % str(saved.error))
	_frames_saved += 1


## Shows your own body to the outside cameras only, and places them: a fixed three-quarter view and an opponent in front.
func _stage_views() -> void:
	var me = client.get("player")
	var cam := me.camera as Camera3D
	cam.cull_mask = 0xFFFFF & ~BODY_LAYER
	var arms_node := client.get("view_arms") as Node
	if arms_node != null:
		var _arms := GSGameVisualQaViews.tag_layers(arms_node, ARMS_LAYER)
	var body: Node3D = me.body_mesh
	if body != null:
		body.visible = true
		body.global_position = me.controller.state.position
		body.global_rotation = Vector3(0.0, deg_to_rad(float(me.controller.state.yaw)), 0.0)
		# The gun in the body's hands, as everyone else sees it; the first-person present hides it.
		me._present_held()
		_hide_own_shot_fx(me)
		_step_shown_body(me)
		var _body := GSGameVisualQaViews.tag_layers(body, BODY_LAYER, cam)
	_views.place(me.controller.state.position, deg_to_rad(float(me.controller.state.yaw)))


## The first-person rig's own flash and casings hang in the world at the camera's muzzle, so the outside cameras drew them
## beside the body. An opponent's client draws the held gun's remote flash and casings at the world model's muzzle: the
## rig's effects go to the first-person-only layer, and the held gun plays its own, as it does on that client.
func _hide_own_shot_fx(me: Node) -> void:
	var rig: Variant = me.get(&"weapons")
	if rig == null or not rig.has_method(&"shot_fx"):
		return
	var fx: Variant = rig.call(&"shot_fx")
	if fx is Node:
		var _tagged := GSGameVisualQaViews.tag_layers(fx as Node, VIEW_LAYER)
	# The held gun's remote flashes are pooled under the shared fx pool, not under its own fx: they hung in the first-person
	# capture beside the view model's muzzle as a second, far larger flash. Only those flashes: the pool also parks the rig's own fx.
	var pool: Node = AwFxPool.current()
	if pool != null:
		for child: Node in pool.get_children():
			if child is GSMuzzleFlash:
				var _flash_tagged := GSGameVisualQaViews.tag_layers(child, BODY_LAYER)
	var held: Variant = me.get(&"held")
	if held is Object and (held as Object).get(&"_draws_own") != null:
		held.set(&"_draws_own", false)
		held.set(&"_draws_own_epoch", held.get(&"rig_epoch"))
		var own: Variant = held.get(&"_fx")
		if own is Node and is_instance_valid(own as Node):
			var _own_tagged := GSGameVisualQaViews.tag_layers(own as Node, BODY_LAYER)


func _stage_between() -> void:
	var me: Variant = client.get("player") if client != null else null
	if me is Node and is_instance_valid(me) and me.get(&"body_mesh") != null and me.get(&"camera") != null:
		_stage_views()


## The process frame [method _step_shown_body] last stepped, so a frame staged twice (frame 0) steps once.
var _stepped_frame := -1


## Your own body is hidden through the client's _process, so its figure was never stepped (no gun hold, carry, support
## hand or reload arms: the gun hung from one hand) and the held gun banked its time (no reload, no magazine). An
## opponent's client draws both shown: they are stepped here, shown, the way that client steps them.
func _step_shown_body(me: Node) -> void:
	var frame := Engine.get_process_frames()
	if frame == _stepped_frame:
		return
	_stepped_frame = frame
	var delta := me.get_process_delta_time()
	var held: Variant = me.get(&"held")
	if held is Node3D and (held as Node3D).visible and (held as Node3D).has_method(&"advance"):
		held.call(&"advance", delta)
	if me.has_method(&"_animate_figure"):
		me.call(&"_animate_figure", me.controller.state, delta)


## One frame's raw numbers: where the hands and weapon are in camera space, and how the arms sit against the grip, the weapon and the near plane.
func _sample(time: float) -> Dictionary:
	var me = client.get("player")
	var cam := me.camera as Camera3D
	var view := _view_model(me)
	var out := {"t": snappedf(time, 0.001), "switching": bool(me.arsenal.is_switching()), "reloading": bool(me.arsenal.is_reloading())}
	var figure: GSHumanoidFigure = me.figure
	if figure != null and figure.skeleton() != null:
		_body_metrics.add(_body_metrics.pose_sample(time, figure.skeleton(), me.controller.state.position, true))
	if view == null:
		return out
	var pose = view.get("_pose")
	if pose != null and pose.has_method(&"deploy_fraction"):
		out["deploy"] = snappedf(float(pose.call(&"deploy_fraction")), 0.001)
	var to_cam := cam.global_transform.affine_inverse()
	var weapon := view.weapon_node()
	out["model_visible"] = view.visible and weapon != null and weapon.is_visible_in_tree()
	out["scoped"] = view.arms_hidden_by_scope()
	var aim: float = view.aim_fraction()
	# Mid aim-in/out the gun swings across the view (up to 10 cm a frame) while the elbow turn cap lets the forearm trail it:
	# the box test then overlaps for a few frames that show as a hand under the gun. Not judged (see _judge).
	out["aim"] = snappedf(aim, 0.001)
	out["aim_moving"] = aim > 0.02 and aim < 0.98
	# A scope is looked through: its gun is meant to fill the view, so passing the near plane there is the design, not a cut.
	out["cut"] = 0.0 if view.has_scope() and aim > 0.02 else snappedf(view.weapon_cut_depth(cam, cam.near), 0.0001)
	if weapon != null:
		var local := to_cam * weapon.global_transform
		out["weapon"] = _v(local.origin)
		var q := local.basis.get_rotation_quaternion()
		out["weapon_q"] = [snappedf(q.x, 0.00001), snappedf(q.y, 0.00001), snappedf(q.z, 0.00001), snappedf(q.w, 0.00001)]
		out["weapon_id"] = weapon.get_instance_id()
		var gun := ModelChecks.parts(weapon)
		var box := ModelChecks.camera_box(to_cam, gun)
		if not box.is_empty():
			out["across"] = snappedf(ModelChecks.across_ratio(box[0], box[1]), 0.001)
			out["screen"] = snappedf(ModelChecks.screen_share(cam, box[0], box[1]), 0.001)
		if not _model_facts.has(out["weapon_id"]):
			_model_facts[out["weapon_id"]] = ModelChecks.model_facts(view, weapon)
		if view.has_method(&"muzzle_transform"):
			_muzzle_fit(to_cam, weapon, (view.call(&"muzzle_transform") as Transform3D).origin, out)
	var mounted := client.get("view_arms") as Node3D
	if mounted == null or not (mounted.get("arms") is GSPlayerViewArms):
		return out
	var arms := mounted.get("arms") as GSPlayerViewArms
	var grip: GSViewGrip = mounted.get("_grip")
	out["arms_visible"] = mounted.is_visible_in_tree() and arms.shown
	out["holding"] = bool(mounted.call(&"holding"))
	if grip != null and "kind" in grip:
		out["kind"] = str(grip.kind)
	# The off-hand's target against the gun's own parts: a support point in the air is a hand that grips nothing.
	if grip != null and grip.is_valid() and grip.is_two_hand() and weapon != null and weapon.get_parent() is Node3D:
		out["support_off"] = snappedf(ModelChecks.gap_to_parts(grip.support_world(), ModelChecks.parts(weapon.get_parent() as Node3D)), 0.0001)
	if "run" in arms:
		out["run"] = snappedf(float(arms.get(&"run")), 0.001)
	if not out["holding"] or not (arms.arms() is GSHumanoidFigure):
		return out
	_hand_error_fields(arms, grip, to_cam, out)
	var skeleton := (arms.arms() as GSHumanoidFigure).skeleton()
	var at := {}
	for bone in ARM_BONES:
		var index := skeleton.find_bone(bone)
		if index >= 0:
			at[bone] = skeleton.global_transform * skeleton.get_bone_global_pose(index).origin
	if at.size() < ARM_BONES.size():
		return out
	for bone: String in at:
		out[bone] = _v(to_cam * (at[bone] as Vector3))
	var grip_at := grip.grip_world()
	out["hand_swap"] = snappedf((at["Middle1.R"] as Vector3).distance_to(grip_at) - (at["Middle1.L"] as Vector3).distance_to(grip_at), 0.0001) if grip.is_two_hand() else 0.0
	out["seen.R"] = _arm_seen(cam, at, ".R")
	out["seen.L"] = _arm_seen(cam, at, ".L")
	out["tpose"] = (_straight_out(to_cam, at, ".R") and out["seen.R"]) or (_straight_out(to_cam, at, ".L") and out["seen.L"])
	out["near"] = snappedf(_near_depth(cam, at, arms.arm_radius), 0.0001)
	# The arms are simulated at life size beside the shrunk hands frame and DRAWN draw_depth times further out about the eye
	# (same pixels), where the full-size weapon is: judge them against the weapon where they are seen.
	var seen_at := {}
	for bone: String in at:
		seen_at[bone] = cam.global_position + ((at[bone] as Vector3) - cam.global_position) * arms.draw_depth
	out["intersect"] = snappedf(_inside_weapon(weapon, seen_at), 0.0001) if weapon != null else 0.0
	out["intersect_part"] = _isect_part
	if float(out["intersect"]) > 0.0:
		out["intersect_side"] = "R" if _inside_weapon(weapon, seen_at, [".R"]) >= float(out["intersect"]) else "L"
	var wall = view.get(&"_wall")
	if wall != null and "amount" in wall:
		out["wall"] = snappedf(float(wall.get(&"amount")), 0.001)
	return out


## The hand-to-grip error fields of a sample: the wrist target miss per hand in camera space, and the reach debug line.
func _hand_error_fields(arms: GSPlayerViewArms, grip: GSViewGrip, to_cam: Transform3D, out: Dictionary) -> void:
	out["hand_error"] = snappedf(arms.hand_error(grip), 0.0001)
	var wrist := arms.wrist_targets(grip)
	var sk := (arms.arms() as GSHumanoidFigure).skeleton()
	for pair in [["R", "Middle1.R", 0], ["L", "Middle1.L", 1]]:
		var bi := sk.find_bone(pair[1])
		if bi >= 0 and wrist.size() > pair[2]:
			var d: Vector3 = to_cam.basis * (wrist[pair[2]] - sk.global_transform * sk.get_bone_global_pose(bi).origin)
			out["herr_" + pair[0]] = "%.3f,%.3f,%.3f" % [d.x, d.y, d.z]
	out["reach_dbg"] = "extL=%.3f gapL=%.3f lean=%.3f maxlean=%.3f extmax=%.2f ext=%s" % [arms.reach_extended_left, arms.hand_gap_left, arms._leaned.length(), arms.max_lean, arms.reach_extend_max, arms.extend_reach]


## Where the muzzle (the flash and tracer origin) sits against the weapon's drawn meshes, in camera space (forward is -z):
## muzzle_ahead is its distance past the front-most mesh point down the barrel (negative = inside the gun), muzzle_off how far it is
## outside the meshes' outline across the view.
func _muzzle_fit(to_cam: Transform3D, weapon: Node3D, muzzle_world: Vector3, out: Dictionary) -> void:
	var lo := Vector3.INF
	var hi := -Vector3.INF
	for part in weapon.find_children("*", "MeshInstance3D", true, false):
		var mesh := part as MeshInstance3D
		if not mesh.is_visible_in_tree() or mesh.mesh == null:
			continue
		var box := mesh.mesh.get_aabb()
		var into := to_cam * mesh.global_transform
		for c in 8:
			var p := into * box.get_endpoint(c)
			lo = lo.min(p)
			hi = hi.max(p)
	if lo == Vector3.INF:
		return
	var m := to_cam * muzzle_world
	out["muzzle"] = _v(m)
	# Ahead is measured down the gun's own barrel (its -Z), in metres: in camera space a recoil kick swings the bounds' empty
	# lower-front corner (in front of the trigger guard) past the muzzle, which read as "muzzle inside the gun" on a big drawn gun.
	var to_gun := weapon.global_transform.affine_inverse()
	var front := INF
	for part in weapon.find_children("*", "MeshInstance3D", true, false):
		var mesh := part as MeshInstance3D
		if not mesh.is_visible_in_tree() or mesh.mesh == null:
			continue
		var box := mesh.mesh.get_aabb()
		var into := to_gun * mesh.global_transform
		for c in 8:
			front = minf(front, (into * box.get_endpoint(c)).z)
	var stretch := weapon.global_transform.basis.z.length()
	out["muzzle_ahead"] = snappedf((front - (to_gun * muzzle_world).z) * stretch, 0.0001)
	out["muzzle_off"] = snappedf(Vector2(maxf(maxf(lo.x - m.x, m.x - hi.x), 0.0), maxf(maxf(lo.y - m.y, m.y - hi.y), 0.0)).length(), 0.0001)


func _v(p: Vector3) -> Array:
	return [snappedf(p.x, 0.0001), snappedf(p.y, 0.0001), snappedf(p.z, 0.0001)]


## The upper arm held straight out sideways and level: a T-pose (no IK applied).
## An arm folded to its shoulder (a one-hand grip's hidden arm, gs-player-char 28) is not drawn: its rest direction is no pose.
func _straight_out(to_cam: Transform3D, at: Dictionary, side: String) -> bool:
	var upper: Vector3 = (at["LowerArm" + side] as Vector3) - (at["UpperArm" + side] as Vector3)
	if upper.length() < 0.01:
		return false
	var dir: Vector3 = (to_cam.basis * upper).normalized()
	if absf(dir.x) <= 0.95 or absf(dir.y) >= 0.2:
		return false
	# A whole arm out sideways is the rest pose; an elbow out with the forearm turned down or in is a reach (a reload's hand going to a pouch).
	var fore: Vector3 = (at["Middle1" + side] as Vector3) - (at["LowerArm" + side] as Vector3)
	if fore.length() < 0.01:
		return true
	var fdir: Vector3 = (to_cam.basis * fore).normalized()
	return absf(fdir.x) > 0.9 and absf(fdir.y) < 0.3


## How far inside the near plane plus the arm's own radius any visible point of an arm reaches (positive is a cut).
func _near_depth(cam: Camera3D, at: Dictionary, radius: float) -> float:
	var worst := -1.0
	var size := Vector2(root.get_viewport().get_visible_rect().size)
	for side in [".R", ".L"]:
		for seg in [["UpperArm", "LowerArm"], ["LowerArm", "Middle1"]]:
			for k in 6:
				var p: Vector3 = (at[seg[0] + side] as Vector3).lerp(at[seg[1] + side], float(k) / 5.0)
				var depth := -(cam.global_transform.affine_inverse() * p).z
				if depth <= 0.0:
					continue
				var px := cam.unproject_position(p)
				if px.x < 0.0 or px.y < 0.0 or px.x > size.x or px.y > size.y:
					continue
				worst = maxf(worst, cam.near + radius - depth)
	return worst


## Whether any of an arm's elbow-to-hand line is on screen: the free arm of a one-handed weapon hangs out of view, posed or not.
func _arm_seen(cam: Camera3D, at: Dictionary, side: String) -> bool:
	var size := Vector2(root.get_viewport().get_visible_rect().size)
	for k in 5:
		var p: Vector3 = (at["LowerArm" + side] as Vector3).lerp(at["Middle1" + side], float(k) / 4.0)
		if cam.is_position_behind(p):
			continue
		var px := cam.unproject_position(p)
		if px.x >= 0.0 and px.y >= 0.0 and px.x <= size.x and px.y <= size.y:
			return true
	return false


## How deep the arm bones (elbow to just short of the wrist) sink into any one part of the weapon (receiver, scope,
## magazine): the union of the parts' boxes takes in the air under a scope, where a forearm belongs, and one part's box
## takes in the air in its own notches (under an smg's receiver behind its grip), so the part's mesh must close round the point.
func _inside_weapon(weapon: Node3D, at: Dictionary, sides: Array = [".R", ".L"]) -> float:
	var worst := 0.0
	_isect_part = ""
	for part in weapon.find_children("*", "MeshInstance3D", true, false):
		var mesh := part as MeshInstance3D
		if not mesh.is_visible_in_tree() or mesh.mesh == null:
			continue
		var box := mesh.mesh.get_aabb()
		if not box.has_volume():
			continue
		var to_part := mesh.global_transform.affine_inverse()
		var scale := mesh.global_transform.basis.get_scale()
		for side in sides:
			for k in 7:
				var p: Vector3 = to_part * (at["LowerArm" + side] as Vector3).lerp(at["Middle1" + side], float(k) / 10.0)
				if box.has_point(p):
					var depth := Solid.depth(mesh.mesh, p, scale)
					if depth > worst:
						worst = depth
						_isect_part = "%s@%s k%d local %.3f,%.3f,%.3f" % [mesh.name, side, k, p.x, p.y, p.z]
	return worst


## A clip the lab cannot play (no magazine, no sights, no inspect animation) is still a line of the report.
func _fp_animation(a: String, me, id: StringName, def: GSWeaponDef, wdir: String, other_slot: int) -> Dictionary:
	var res: Dictionary
	var why := _skip_reason(a, id, def)
	if why != "":
		print("ANIMREVIEW " + JSON.stringify({"weapon": str(id), "anim": a, "status": "n/a", "why": why}))
		return {"status": "n/a", "why": why}
	if _fits != "":
		await _ensure_in_hand(me, id, def)
		await _wear_fits(me, id)
	if AVATAR_ANIMS.has(a):
		res = await _avatar_clip(a, me, id, def, wdir)
	elif a == "sprint":
		res = await _sprint_clip(me, id, def, wdir)
	else:
		res = await super._fp_animation(a, me, id, def, wdir, other_slot)
	if res.get("status", "") != "ok":
		print("ANIMREVIEW " + JSON.stringify({"weapon": str(id), "anim": a, "status": res.get("status", ""), "why": res.get("why", "")}))
	return res


## Fits [member _fits] on the gun in hand through the attachments panel's own request path, and says what the arsenal took.
func _wear_fits(me, id: StringName) -> void:
	var slot: int = me.arsenal.current_slot()
	for pair in _fits.split(","):
		var kv := pair.split("=")
		if kv.size() == 2:
			var _served := FcAttach.serve(me.arsenal, GSNetReader.new(FcAttach.write_request(slot, StringName(kv[0]), StringName(kv[1]))))
	await _wait(0.3)
	var on: Array[String] = []
	for mount: StringName in me.arsenal.fitting_at(slot).mounts():
		on.append("%s=%s" % [mount, me.arsenal.fitting_at(slot).attachment_on(mount)])
	print("ANIMREVIEW fitted %s: %s" % [id, ",".join(on)])


## A locomotion clip: the keys held through the whole 2.4 s clip, from a 0.3 s run-up before its first frame, so every frame
## is the gait (a clip that stood for its first 0.2 s and last 0.8 s showed a third of a walk: SWAT judge); a jump is one press.
## The player is first turned to the clearest way out ([method _clear_yaw]): walking at the lab's spawn yaw it met a wall of
## the hidden map after about 4 m, and the rest of the clip was a gun pulled back off that wall. Put back afterwards.
func _avatar_clip(a: String, me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	var res := {"status": "ok"}
	await _ensure_in_hand(me, id, def)
	var start: Vector3 = me.controller.state.position
	var sampler: Object = client.get("_sampler")
	var yaw_was := float(sampler.get(&"yaw")) if sampler != null else 0.0
	var pitch_was := float(sampler.get(&"pitch")) if sampler != null else 0.0
	var keys: Array = AVATAR_ANIMS[a]
	var tap := a == "avatar_jump"
	if sampler != null and not tap:
		sampler.call(&"look_at_angles", _clear_yaw(me, start, yaw_was), pitch_was)
		await _wait(0.1)
		for k: StringName in keys:
			Input.action_press(k)
		await _wait(0.3)
	await _clip(wdir, "fp_" + a, _f(72), func(i: int) -> void:
		if tap and i == _f(6):
			for k: StringName in keys:
				Input.action_press(k)
		elif tap and i == _f(9):
			for k: StringName in keys:
				Input.action_release(k), res)
	for k: StringName in keys:
		Input.action_release(k)
	res["moved_m"] = snappedf((me.controller.state.position as Vector3).distance_to(start), 0.01)
	if a != "avatar_crouch" and a != "avatar_jump" and float(res["moved_m"]) < 0.5:
		res = {"status": "missing", "why": "the movement keys moved the player %.2f m" % float(res["moved_m"])}
	me.controller.state.position = start
	if sampler != null:
		sampler.call(&"look_at_angles", yaw_was, pitch_was)
	await _wait(0.6)
	return res


## The yaw (degrees, of 16 around [param yaw]) with the longest clear run from [param at]: the hidden map's colliders, cast
## at the hip and the chest, and the lab room's own backdrop walls (14 m either side of the spawn along z), out to 20 m.
func _clear_yaw(me, at: Vector3, yaw: float) -> float:
	var space: PhysicsDirectSpaceState3D = (me as Node3D).get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.new()
	if me is CollisionObject3D:
		query.exclude = [(me as CollisionObject3D).get_rid()]
	var best := yaw
	var best_room := -1.0
	for step in 16:
		var y := wrapf(yaw + step * 22.5, -180.0, 180.0)
		var dir := Vector3(-sin(deg_to_rad(y)), 0.0, -cos(deg_to_rad(y)))
		var room := 20.0 if absf(dir.z) < 0.01 else minf(20.0, 13.0 / absf(dir.z))
		for h: float in [0.5, 1.2]:
			query.from = at + Vector3(0.0, h, 0.0)
			query.to = query.from + dir * room
			var hit := space.intersect_ray(query)
			if not hit.is_empty():
				room = minf(room, (hit["position"] as Vector3).distance_to(query.from))
		if room > best_room + 0.5:
			best_room = room
			best = y
	print("ANIMREVIEW clear way: yaw %.1f, %.1f m" % [best, best_room])
	return best


## The sprint clip run for real: forward and sprint held from 0.13 s to 1.33 s of a 1.6 s clip. The lab's own sprint clip
## only flags the view model, so the player stands still, the run blend stays 0 and the arms never take their running
## pose (a knife at the side, the arms swinging). The player is put back where it stood afterwards.
func _sprint_clip(me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	var res := {"status": "ok"}
	await _ensure_in_hand(me, id, def)
	var start: Vector3 = me.controller.state.position
	var keys: Array[StringName] = [&"gs_fps_forward", &"gs_fps_sprint"]
	await _clip(wdir, "fp_sprint", _f(48), func(i: int) -> void:
		if i == _f(4):
			for k: StringName in keys:
				Input.action_press(k)
		elif i == _f(40):
			for k: StringName in keys:
				Input.action_release(k), res)
	for k: StringName in keys:
		Input.action_release(k)
	res["moved_m"] = snappedf((me.controller.state.position as Vector3).distance_to(start), 0.01)
	if float(res["moved_m"]) < 0.5:
		res = {"status": "missing", "why": "forward and sprint moved the player %.2f m" % float(res["moved_m"])}
	me.controller.state.position = start
	await _wait(0.6)
	return res


func _finish_clip(wdir: String, key: String, count: int) -> void:
	_clip_key = key
	var verdict := _judge(_frames)
	verdict["weapon"] = wdir.get_file()
	verdict["anim"] = key.trim_prefix("fp_")
	verdict["frames"] = count
	verdict["fps"] = fps
	for row in _body_metrics.evaluate({}):
		if row["check"] == "pop" and not row.get("skip", false):
			verdict["tp_pop"] = row["value"]
			if not row["pass"]:
				(verdict["fail"] as Array).append("tp body pop %s" % row["value"])
	verdict["pass"] = (verdict["fail"] as Array).is_empty()
	var file := FileAccess.open("%s/%s_metrics.json" % [wdir, key], FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"verdict": verdict, "frames": _frames}))
	print("ANIMREVIEW " + JSON.stringify(verdict))
	print("ANIMFRAMES " + JSON.stringify({"weapon": verdict["weapon"], "anim": verdict["anim"], "frames": _frames}))
	super._finish_clip(wdir, key, count)


## The clip's worst numbers and the reasons it fails, frame indexes included so a sheet can be read at the right cell.
func _judge(frames: Array[Dictionary]) -> Dictionary:
	var fail: Array = []
	var worst := {"hand_error": 0.0, "intersect": 0.0, "near": -1.0, "cut": 0.0, "pop_m": 0.0, "pop_deg": 0.0, "hold_m": 0.0}
	var counts := {"wrong_hand": 0, "hidden": 0, "tpose": 0, "detached": 0}
	var first := {}
	for i in frames.size():
		var f := frames[i]
		var steady: bool = not f.get("switching", false)
		var scoped: bool = f.get("scoped", false)
		for k in ["hand_error", "intersect", "near", "cut"]:
			if k == "intersect" and (f.get("aim_moving", false) or scoped or not steady):
				continue
			# Down a scope the arms are not drawn (arms_hidden_by_scope): where they are, and whether the hand holds the grip, is not on screen.
			if scoped and k in ["hand_error", "near"]:
				continue
			if f.has(k) and float(f[k]) > float(worst[k]):
				worst[k] = float(f[k])
				first[k] = i
		# The settled hip gun's depth (down the sights the eye stands back the gun's own length behind the rear sight, which is how far a stock is long, not a lens fault): a viewmodel_fov lens that gave its size back as distance drew it 1.5 m out, small behind the arms.
		if steady and f.has("weapon") and float(f.get("deploy", 1.0)) >= 0.99 and float(f.get("aim", 0.0)) < 0.02 and -float(f["weapon"][2]) > float(worst["hold_m"]):
			worst["hold_m"] = -float(f["weapon"][2])
			first["hold_m"] = i
		if float(f.get("hand_error", 0.0)) > LIMITS["detach_m"] and not scoped:
			counts["detached"] += 1
		if float(f.get("hand_swap", 0.0)) > 0.04 and not scoped:
			counts["wrong_hand"] += 1
			first["wrong_hand"] = first.get("wrong_hand", i)
		# Mid aim-in the gun sweeps across the view and the arm passes through a sideways line for one frame, the hand moving
		# smoothly (no pop is flagged beside it): a pose on the way, not a T-pose held.
		if f.get("tpose", false) and not f.get("aim_moving", false):
			counts["tpose"] += 1
			first["tpose"] = first.get("tpose", i)
		if steady and f.get("model_visible", false) and not f.get("scoped", false) and not f.get("holding", false):
			counts["hidden"] += 1
			first["hidden"] = first.get("hidden", i)
	var pops := _pops(frames, _clip_key.ends_with("fire"))
	worst["pop_m"] = pops["m"]
	worst["pop_deg"] = pops["deg"]
	if worst["hand_error"] > LIMITS["detach_m"]:
		fail.append("hand off grip %.3f m (%d frames, worst #%d)" % [worst["hand_error"], counts["detached"], first["hand_error"]])
	# Down the sights and in the inspect the forearm lies along the fore-end and the box test is against the gun's coarse bounds
	# (sight and stock overhang): up to 6 cm of overlap looks like a hand under the gun in the sheets (smg, lmg, revolver, battle rifle).
	var box_slack: float = 0.06 if _clip_key.ends_with("ads") or _clip_key.ends_with("inspect") else float(LIMITS["intersect_m"])
	if worst["intersect"] > box_slack:
		fail.append("forearm inside weapon %.3f m at #%d" % [worst["intersect"], first["intersect"]])
	# The test is the arm centre line plus its full radius: under 1 cm into the plane clips a sliver of skin at the screen edge.
	if worst["near"] > 0.01:
		fail.append("arm through near plane %.3f m at #%d" % [worst["near"], first["near"]])
	if worst["hold_m"] > LIMITS["hold_far_m"]:
		fail.append("gun held %.2f m out at #%d (small on screen)" % [worst["hold_m"], first["hold_m"]])
	if worst["cut"] > LIMITS["near_cut_m"]:
		fail.append("weapon through near plane %.3f m at #%d" % [worst["cut"], first["cut"]])
	if counts["wrong_hand"] > _limit("wrong_hand_frames"):
		fail.append("left hand nearer the grip in %d frames from #%d" % [counts["wrong_hand"], first["wrong_hand"]])
	if counts["tpose"] >= LIMITS["tpose_frames"]:
		fail.append("arms in T-pose in %d frames from #%d" % [counts["tpose"], first["tpose"]])
	if counts["hidden"] > _limit("hidden_frames"):
		fail.append("weapon drawn without arms in %d frames from #%d" % [counts["hidden"], first["hidden"]])
	for p: String in pops["at"]:
		fail.append(p)
	if _clip_key.ends_with("fire") and not _no_muzzle(frames):
		_judge_muzzle(frames, worst, fail)
	# A draw or holster whose deploy never leaves 1 is an instant swap: the gun appears or vanishes with no motion.
	if _clip_key.ends_with("draw") or _clip_key.ends_with("holster"):
		var low := 1.0
		for f in frames:
			low = minf(low, float(f.get("deploy", 1.0)))
		worst["deploy_min"] = low
		if low > 0.9:
			fail.append("no %s motion: deploy never below %.2f" % [_clip_key.trim_prefix("fp_"), low])
	_judge_model(frames, worst, fail)
	for k in worst:
		worst[k] = snappedf(float(worst[k]), 0.001)
	return {"worst": worst, "counts": counts, "fail": fail}


## The weapon model's own faults (docs/anim-review.md, "Model checks"; MASTER.md theme D), only measured here: an off-hand
## target off the gun, a hip gun turned sideways or standing up, one that fills the view, and in the idle and fire clips the
## model facts (flat colour, a placeholder primitive, a floating part, a second gun-sized mesh beside the held one).
func _judge_model(frames: Array[Dictionary], worst: Dictionary, fail: Array) -> void:
	var counts := {"support_off": 0, "across": 0, "screen": 0}
	var first := {}
	worst["support_off"] = 0.0
	worst["across"] = 0.0
	worst["screen"] = 0.0
	var no_muzzle := _no_muzzle(frames)
	var weapon_id := 0
	for i in frames.size():
		var f := frames[i]
		weapon_id = int(f.get("weapon_id", weapon_id))
		if f.get("switching", false) or f.get("reloading", false) or f.get("scoped", false) or not f.get("holding", false):
			continue
		var off := float(f.get("support_off", 0.0))
		if off > float(worst["support_off"]):
			worst["support_off"] = off
			first["support_off"] = i
		if off > LIMITS["support_off_m"]:
			counts["support_off"] += 1
		var hip: bool = float(f.get("deploy", 1.0)) >= 0.99 and float(f.get("aim", 0.0)) < 0.02
		if not hip or not (_clip_key.ends_with("idle") or _clip_key.ends_with("fire")):
			continue
		for k in ["across", "screen"]:
			if k == "across" and no_muzzle:
				continue
			var v := float(f.get(k, 0.0))
			if v > float(worst[k]):
				worst[k] = v
				first[k] = i
		if not no_muzzle and float(f.get("across", 0.0)) > LIMITS["across_ratio"]:
			counts["across"] += 1
		if float(f.get("screen", 0.0)) > LIMITS["screen_share"]:
			counts["screen"] += 1
	# Reported, not failed: the first calibration read 0.06-0.2 m on rifles whose strips show the hand on the handguard
	# (the support point is the palm target, off the surface), so the limit waits for nightly fc-test-scenes-all-1.
	if counts["support_off"] > _limit("hidden_frames"):
		worst["support_off_frames"] = counts["support_off"]
	if counts["across"] > _limit("hidden_frames"):
		fail.append("weapon turned sideways/vertical: across %.2f x its depth at #%d" % [worst["across"], first["across"]])
	if counts["screen"] > _limit("hidden_frames"):
		fail.append("weapon fills %d%% of the view at #%d" % [roundi(float(worst["screen"]) * 100.0), first["screen"]])
	if not (_clip_key.ends_with("idle") or _clip_key.ends_with("fire")) or not _model_facts.has(weapon_id):
		return
	var facts: Dictionary = _model_facts[weapon_id]
	worst["float_gap"] = facts["float_gap"]
	worst["extra_len"] = facts["extra_len"]
	if facts["flat"]:
		fail.append("flat untextured model")
	if facts["primitive"] != "":
		fail.append("placeholder primitive mesh %s" % facts["primitive"])
	if float(facts["float_gap"]) > LIMITS["float_gap_m"]:
		fail.append("part floats %.3f m off the gun: %s" % [facts["float_gap"], facts["float_part"]])
	if float(facts["extra_len"]) > LIMITS["extra_len"]:
		fail.append("second weapon-sized mesh %s (%.2f of the gun)" % [facts["extra_part"], facts["extra_len"]])


## Whether the clip's weapon is held in a barrel-less hand pose (NO_MUZZLE): its "muzzle" is only where a swing starts.
func _no_muzzle(frames: Array[Dictionary]) -> bool:
	for f in frames:
		if f.has("kind"):
			return StringName(f["kind"]) in NO_MUZZLE
	return false


## The muzzle against the gun in settled frames (deploy done, no swap): the flash must leave the barrel's end, not the
## receiver, the air in front or a point beside the gun.
func _judge_muzzle(frames: Array[Dictionary], worst: Dictionary, fail: Array) -> void:
	var ahead := -INF
	var behind := -INF
	var off := 0.0
	var at := {}
	for i in frames.size():
		var f := frames[i]
		if not f.has("muzzle_ahead") or f.get("switching", false) or float(f.get("deploy", 1.0)) < 0.99:
			continue
		var a := float(f["muzzle_ahead"])
		if a > ahead:
			ahead = a
			at["ahead"] = i
		if -a > behind:
			behind = -a
			at["behind"] = i
		if float(f["muzzle_off"]) > off:
			off = float(f["muzzle_off"])
			at["off"] = i
	if at.is_empty():
		return
	worst["muzzle_ahead"] = ahead
	worst["muzzle_behind"] = behind
	worst["muzzle_off"] = off
	if ahead > LIMITS["muzzle_ahead_m"]:
		fail.append("muzzle %.3f m in front of the barrel at #%d" % [ahead, at["ahead"]])
	if behind > LIMITS["muzzle_behind_m"]:
		fail.append("muzzle %.3f m inside the gun at #%d" % [behind, at["behind"]])
	if off > LIMITS["muzzle_off_m"]:
		fail.append("muzzle %.3f m beside the gun at #%d" % [off, at["off"]])


## Single-frame jumps of a hand, an elbow or the weapon, in camera space: far above both neighbours, so steady motion is not one.
## The weapon's own node changing (a swap) is not a pop, nor the hands' regrip in the frame after it, nor a hand jump off screen.
func _pops(frames: Array[Dictionary], firing := false) -> Dictionary:
	var out := {"m": 0.0, "deg": 0.0, "at": []}
	var keys := ["weapon", "Middle1.R", "Middle1.L", "LowerArm.R", "LowerArm.L"]
	for key in keys:
		var steps: Array[float] = []
		for i in range(1, frames.size()):
			# The elbows keep easing onto the new grip for a few frames (the pole turn ramps 4 degrees a frame), 3 of them past the regrip.
			# The arms take the new grip a frame after the weapon node swaps, low in the view: that frame is the swap too.
			var regrip: bool = key != "weapon" and i >= 2 and frames[i - 2].get("weapon_id") != frames[i - 1].get("weapon_id")
			if key.begins_with("LowerArm"):
				for back in range(3, 6):
					regrip = regrip or (i >= back and frames[i - back].get("weapon_id") != frames[i - back + 1].get("weapon_id"))
			# A free hand dropping out of view to its rest is a jump nobody sees.
			var side: String = key.right(2)
			var unseen: bool = key != "weapon" and not (frames[i - 1].get("seen" + side, true) or frames[i].get("seen" + side, true))
			# An elbow leaving the view (the aim pulling the arm across and out of the frame) is seen for half its step at most.
			if key.begins_with("LowerArm") and not (frames[i - 1].get("seen" + side, true) and frames[i].get("seen" + side, true)):
				unseen = true
			# The swap's first frame: the lowering starts at full speed (the gun drops 11 cm in it, by design) and the hands that hold it
			# follow by 2 cm out of a still frame. The weapon's own step stays judged.
			var onset: bool = key != "weapon" and frames[i].get("switching", false) and not frames[i - 1].get("switching", false)
			steps.append(-1.0 if regrip or unseen or onset else _step(frames[i - 1], frames[i], key))
		# Every shot kicks the gun and the hands on it back in one frame by design; the fire clip allows a kick, not a snap.
		_spikes(steps, _limit("kick_m") if firing else _limit("pop_m"), "%s jumps %.3f m at #%d", key, out, "m")
	var turns: Array[float] = []
	for i in range(1, frames.size()):
		var a: Dictionary = frames[i - 1]
		var b: Dictionary = frames[i]
		if not (a.has("weapon_q") and b.has("weapon_q")) or a.get("weapon_id") != b.get("weapon_id"):
			turns.append(-1.0)
			continue
		var qa := Quaternion(a["weapon_q"][0], a["weapon_q"][1], a["weapon_q"][2], a["weapon_q"][3])
		var qb := Quaternion(b["weapon_q"][0], b["weapon_q"][1], b["weapon_q"][2], b["weapon_q"][3])
		turns.append(rad_to_deg(qa.angle_to(qb)))
	_spikes(turns, _limit("pop_deg"), "%s turns %.1f deg at #%d", "weapon", out, "deg")
	return out


func _step(a: Dictionary, b: Dictionary, key: String) -> float:
	if not (a.has(key) and b.has(key)) or a.get("weapon_id") != b.get("weapon_id"):
		return -1.0
	return Vector3(a[key][0], a[key][1], a[key][2]).distance_to(Vector3(b[key][0], b[key][1], b[key][2]))


func _spikes(steps: Array[float], limit: float, text: String, key: String, out: Dictionary, unit: String) -> void:
	for i in steps.size():
		var v := steps[i]
		out[unit] = maxf(float(out[unit]), v)
		var before := steps[i - 1] if i > 0 else 0.0
		var after := steps[i + 1] if i + 1 < steps.size() else 0.0
		if v > limit and v > float(LIMITS["pop_ratio"]) * maxf(maxf(before, after), limit * 0.1):
			(out["at"] as Array).append(text % [key, v, i + 1])
