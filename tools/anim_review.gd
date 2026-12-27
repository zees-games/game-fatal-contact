extends "weapon_lab.gd"

## The animation review: the weapon lab's first-person clips, plus two outside views of your own body (behind-right, and an opponent's view from in front) and numeric glitch metrics per frame, judged
## per clip. See docs/anim-review.md; run through tools/anim_review.sh. The avatar_* clips (walk, strafe, run, crouch, jump) move the player with the weapon held, for the body's locomotion. Per clip
## it prints an `ANIMREVIEW {json}` verdict line and an `ANIMFRAMES {json}` line with every frame's numbers (both travel on stdout, since a GPU box only sends PNGs back).

const Solid := preload("anim_review_solid.gd")
const FcAttach := preload("../game/fc_attach.gd")
const ClipRules := preload("fc_clip_rules.gd")
const ModelChecks := preload("fc_view_model_checks.gd")
const Moves := preload("anim_review_moves.gd")
const All := preload("anim_review_all.gd")
const Judge := preload("anim_review_judge.gd")
## Your own body draws only in the third-person view; the arms only in the first-person one.
const BODY_LAYER := 1 << 18
const ARMS_LAYER := 1 << 17
const VIEW_LAYER := 1 << 19
## The canvas layer bit the scope overlay is drawn on in the first-person frames (see _hide_ui).
const SCOPE_CANVAS := 1 << 19
const ARM_BONES: PackedStringArray = ["UpperArm.R", "LowerArm.R", "Middle1.R", "UpperArm.L", "LowerArm.L", "Middle1.L"]
## The keys each avatar clip holds. FC's plain forward is its run (5.74 m/s, the run clip), so the walk clip holds Walk too:
## without it the clip named a walk showed a run, and the judge read the gait as a sprint on a walk (SWAT judge).
const AVATAR_ANIMS := {"avatar_walk": [&"gs_fps_forward", &"gs_fps_walk"], "avatar_strafe": [&"gs_fps_left"],
	"avatar_run": [&"gs_fps_forward", &"gs_fps_sprint"], "avatar_crouch": [&"gs_fps_crouch"],
	"avatar_crouch_walk": [&"gs_fps_forward", &"gs_fps_crouch"], "avatar_jump": [&"gs_fps_jump"],
	"avatar_back": [&"gs_fps_back"], "avatar_death": []}

## The behind-right and opponent cameras, shared with every game (gs-game docs/visual-qa.md).
var _views: GSGameVisualQaViews = null
var _frames: Array[Dictionary] = []
var _isect_part := ""
var _body_metrics := GSClipMetrics.new()
var _clip_key := ""
## --fit optic=holo,muzzle=suppressor: the attachments every reviewed gun wears for every clip (it must offer them).
## The first frame of the clip being sampled: the gun parts' resting pose.
var _parts_base := {}
## Failures a clip found while setting itself up, added to its verdict.
var _extra_fail: Array[String] = []
const STALL_MS := 120000
var _script_errors: ScriptErrors
var _watched_frames := 0
var _watched_at := 0
var _quitting := false
var _fits := ""
## ModelChecks.model_facts per built weapon (instance id): they do not change over a clip.
var _model_facts := {}
var _downed := false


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
		for a in All.expand(anims, StringName(id_s), def):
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
	_script_errors = ScriptErrors.new()
	OS.add_logger(_script_errors)
	var _watching := process_frame.connect(_watch)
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
	_views.setup(root, root.world_3d)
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


func _save_frame(d: String, i: int, vp: Viewport = null) -> void:
	if vp != null or _views == null:
		await super._save_frame(d, i, vp)
		return
	if i == 0:
		_frames.clear()
		_parts_base.clear()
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
	if body != null and not _downed:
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
		out["weapon"] = ModelChecks.vec(local.origin)
		var q := local.basis.get_rotation_quaternion()
		out["weapon_q"] = [snappedf(q.x, 0.00001), snappedf(q.y, 0.00001), snappedf(q.z, 0.00001), snappedf(q.w, 0.00001)]
		out["weapon_id"] = weapon.get_instance_id()
		All.probe(me, weapon, _parts_base, out)
		var gun := ModelChecks.parts(weapon)
		var box := ModelChecks.camera_box(to_cam, gun)
		if not box.is_empty():
			out["across"] = snappedf(ModelChecks.across_ratio(box[0], box[1]), 0.001)
			out["screen"] = snappedf(ModelChecks.screen_share(cam, box[0], box[1]), 0.001)
		if not _model_facts.has(out["weapon_id"]):
			_model_facts[out["weapon_id"]] = ModelChecks.model_facts(view, weapon)
		if view.has_method(&"muzzle_transform"):
			_muzzle_fit(to_cam, weapon, (view.call(&"muzzle_transform") as Transform3D).origin, out)
	return _sample_arms(out, view, cam, to_cam, weapon)


## The arms half of a sample: where the mounted arms sit against the grip, the weapon and the near plane.
func _sample_arms(out: Dictionary, view, cam: Camera3D, to_cam: Transform3D, weapon: Node3D) -> Dictionary:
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
		out["support_off"] = snappedf(ModelChecks.gap_to_parts(ModelChecks.support_on_gun(view, grip), ModelChecks.parts(weapon.get_parent() as Node3D)), 0.0001)
	if "run" in arms:
		out["run"] = snappedf(float(arms.get(&"run")), 0.001)
	if not out["holding"] or not (arms.arms() is GSHumanoidFigure):
		return out
	if grip == null or grip.kind != GSViewHandPoses.FISTS: _hand_error_fields(arms, grip, to_cam, out)  # bare fists hold no grip; a sprint pumps them off it
	var skeleton := (arms.arms() as GSHumanoidFigure).skeleton()
	var at := {}
	for bone in ARM_BONES:
		var index := skeleton.find_bone(bone)
		if index >= 0:
			at[bone] = skeleton.global_transform * skeleton.get_bone_global_pose(index).origin
	if at.size() < ARM_BONES.size():
		return out
	for bone: String in at:
		out[bone] = ModelChecks.vec(to_cam * (at[bone] as Vector3))
	var grip_at := grip.grip_world()
	out["hand_swap"] = snappedf((at["Middle1.R"] as Vector3).distance_to(grip_at) - (at["Middle1.L"] as Vector3).distance_to(grip_at), 0.0001) if grip.is_two_hand() else 0.0
	var screen := Vector2(root.get_viewport().get_visible_rect().size)
	out["seen.R"] = ModelChecks.arm_seen(cam, at, screen, ".R")
	out["seen.L"] = ModelChecks.arm_seen(cam, at, screen, ".L")
	out["tpose"] = (ModelChecks.straight_out(to_cam, at, ".R") and out["seen.R"]) or (ModelChecks.straight_out(to_cam, at, ".L") and out["seen.L"])
	out["near"] = snappedf(ModelChecks.near_depth(cam, at, arms.arm_radius, screen), 0.0001)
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
	out["muzzle"] = ModelChecks.vec(m)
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


func _first_person(id: StringName, def: GSWeaponDef, wdir: String, anims: PackedStringArray) -> void:
	await super._first_person(id, def, wdir, All.expand(anims, id, def))


## A script error, or two minutes with no new frame (a clip's coroutine died), ends the run instead of hanging it.
func _watch() -> void:
	var now := Time.get_ticks_msec()
	if _frames_saved != _watched_frames or _watched_at == 0:
		_watched_frames = _frames_saved
		_watched_at = now
	var why := _script_errors.first
	if why == "" and _frames_saved > 0 and now - _watched_at > STALL_MS:
		why = "no new frame for %d s" % (STALL_MS / 1000)
	if why != "" and not _quitting:
		_quitting = true
		printerr("anim_review: SCRIPT ERROR or stall, quitting: %s" % why)
		print("ANIMREVIEW " + JSON.stringify({"weapon": "-", "anim": "run", "status": "missing", "why": why}))
		quit(3)


class ScriptErrors extends Logger:
	var first := ""

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int,
			_backtraces: Array[ScriptBacktrace]) -> void:
		if type == ERROR_TYPE_SCRIPT and first == "":
			first = "%s:%d %s" % [file, line, rationale if rationale != "" else code]


## A clip the lab cannot play (no magazine, no sights, no inspect animation) is still a line of the report.
func _fp_animation(a: String, me, id: StringName, def: GSWeaponDef, wdir: String, other_slot: int) -> Dictionary:
	var res: Dictionary
	var why := "" if All.handles(a, def) else _skip_reason(a, id, def)
	if why != "":
		print("ANIMREVIEW " + JSON.stringify({"weapon": str(id), "anim": a, "status": "n/a", "why": why}))
		return {"status": "n/a", "why": why}
	if _fits != "":
		await _ensure_in_hand(me, id, def)
		await _wear_fits(me, id)
	if All.handles(a, def):
		res = await All.clip(self, a, me, id, def, wdir)
	elif a == "avatar_death":
		res = await _death_clip(me, id, def, wdir)
	elif AVATAR_ANIMS.has(a):
		res = await _avatar_clip(a, me, id, def, wdir)
	elif Moves.handles(a):
		res = await Moves.clip(self, a, me, id, def, wdir)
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


## A locomotion clip: the keys held through the whole 2.4 s clip, from a 0.3 s run-up before its first frame, so every frame is the gait (a clip that
## stood for its first 0.2 s and last 0.8 s showed a third of a walk: SWAT judge); a jump is one press.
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


## A death shot from the front: the body as everyone else sees it falls into the client's ragdoll yard, then is mended.
func _death_clip(me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	var res := {"status": "ok"}
	await _ensure_in_hand(me, id, def)
	var yard := client.get(&"ragdolls") as Node3D
	var made: Array[Node3D] = []
	await _clip(wdir, "fp_avatar_death", _f(48), func(i: int) -> void:
		if i != _f(6):
			return
		var death := GSPlayerDeath.new()
		death.direction = Basis(Vector3.UP, deg_to_rad(float(me.controller.state.yaw))).z
		_downed = true
		var fell: Node3D = me.fall_body(yard, death)
		if fell != null:
			made.append(fell)
			var _tagged := GSGameVisualQaViews.tag_layers(fell, BODY_LAYER), res)
	_downed = false
	for node in made:
		if is_instance_valid(node):
			node.queue_free()
	me.call(&"_mend_body")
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
	var verdict := Judge.new(fps, _clip_key, _model_facts).judge(_frames)
	verdict["weapon"] = wdir.get_file()
	verdict["anim"] = key.trim_prefix("fp_")
	verdict["frames"] = count
	verdict["fps"] = fps
	(verdict["fail"] as Array).append_array(All.checks(_frames, verdict["anim"], StringName(verdict["weapon"]),
		AwWeaponCatalogue.table()[StringName(verdict["weapon"])]))
	(verdict["fail"] as Array).append_array(_extra_fail)
	All.excuse(verdict["fail"], AwWeaponCatalogue.table()[StringName(verdict["weapon"])])
	_extra_fail.clear()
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
