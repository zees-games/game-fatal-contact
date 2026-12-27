extends GSGameRealMatch

## The real-match capture (docs/real-match-review.md) on gs-game's GSGameRealMatch: the shipped client (res://game/fc.tscn, offline, its own HUD, the
## shipped video settings or the low tier) playing a real map in free-for-all or team deathmatch with bots, one clip per weapon.

const FcPresentation := preload("../game/fc_presentation.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")

## Settings the low tier sets (the shipped default tier sets none: it is the build's own).
const LOW_TIER := {&"fx_quality": 0, &"texture_quality": 0, &"render_scale": 0.5}
## Settings the high tier sets: the downloaded High weapon textures, which no other tier draws.
const HIGH_TIER := {&"texture_quality": 2}
## Weapons given before each clip's own and swapped through ([member SWAP_ROUNDS] times every slot) before it is held.
const SWAP_KIT: Array[StringName] = [&"knife", &"derringer", &"lmg", &"frag"]
const SWAP_ROUNDS := 3
const LAUNCHER_CLIPS: Array[String] = ["quad_launcher", "grenade_launcher", "rocket_launcher"]
const LAUNCHER_WAIT := 0.04
## Bolt guns fire once per press (gs-game's base drive presses fire every 9th frame and holds it), so their FP frame on the press
## frame is filmed LAUNCHER_WAIT after it, as a launcher's: saved on the press tick it always showed the gun before the shot and the
## next frame, 0.3 s on, the bolt already working: no clip ever showed a flash or a kick (FC judge round 6, marksman/sniper).
const BOLT_CLIPS: Array[String] = ["marksman", "sniper"]
const ClipRules := preload("fc_clip_rules.gd")
const Bindings := preload("../game/fc_bindings.gd")
const PlayerBody := preload("../game/fc_player_body.gd")
const RailDriven := preload("../examples/headless_figure_rail_driven.gd")
## Frames between two presses of an action clip's key (the press frame is filmed on its tick; the rest show the action play out).
const ACTION_EVERY := 5
const ACTIONS: PackedStringArray = ["fire", "reload", "draw", "ads", "sprint", "jump", "melee", "crouch", "lookdown", "lookdown_run"]

## The actions of --actions; empty films each weapon with the base drive (walk, jump, fire bursts).
var actions: PackedStringArray = []
## The attachment ids of --fit, put on the filmed weapon.
var fits: PackedStringArray = []
var _listing := false
## The frame [method _drive] last drove (the base drive's fire press is every 9th, held for 6).
## Capture frames (about 0.3 s each) the drive keeps fire off after a reload ends.
const RELOAD_HOLD_FRAMES := 4
## Below this much of a switch both weapons are out of the frame.
const SWAP_BOTTOM := 0.1
var _hold_left := 0
var _frame_i := -1


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	_listing = args.has("--list")
	for a in args:
		if a.begins_with("--actions="):
			actions = a.trim_prefix("--actions=").split(",", false)
		elif a.begins_with("--fit="):
			fits = a.trim_prefix("--fit=").split(",", false)
	var at := args.find("--actions")
	if at >= 0 and at + 1 < args.size():
		actions = args[at + 1].split(",", false)
	var fit_at := args.find("--fit")
	if fit_at >= 0 and fit_at + 1 < args.size():
		fits = args[fit_at + 1].split(",", false)
	super()
	preload("../game/fc_weapon_roles.gd").ensure()
	if clips.size() == 1 and clips[0] == "all":
		clips = PackedStringArray(ClipRules.weapon_ids())
	if actions.is_empty():
		return
	var expanded := PackedStringArray()
	for weapon in clips:
		var def: GSWeaponDef = AwWeaponCatalogue.table().get(StringName(weapon))
		for action in actions:
			var why := ClipRules.skip_reason(action, StringName(weapon), def) if def != null else "unknown weapon"
			if why == "" and not ACTIONS.has(action):
				why = "unknown action"
			if why != "":
				print("VISUALQA " + JSON.stringify({"item": weapon, "clip": action, "status": "skip", "why": why}))
				continue
			expanded.append("%s@%s" % [weapon, action])
	clips = expanded


## --list: the plan instead of the run. Each `<weapon>@<action>` clip is the row (weapon, action); a plain clip is (weapon, "play").
func _run() -> void:
	if not _listing:
		await super()
		return
	var pairs: Array[PackedStringArray] = []
	for clip in clips:
		var parts := clip.split("@")
		pairs.append(PackedStringArray([parts[0], parts[1] if parts.size() > 1 else "play"]))
	for line in GSGameVisualQaCapture.plan_lines("res://tools/real_match.gd", pairs):
		print(line)
	print("VISUALQA_DONE %d planned" % pairs.size())
	quit(0 if not pairs.is_empty() else 2)


static func _weapon_of(clip: String) -> String:
	return clip.get_slice("@", 0)


static func _action_of(clip: String) -> String:
	return clip.get_slice("@", 1) if clip.contains("@") else ""


## An action clip holds its own key on the press frames and walks the route between them; a plain clip is the base drive.
func _drive(me: Node, i: int) -> void:
	_frame_i = i
	var action := _action_of(_asked)
	if action == "":
		super(me, i)
		_hold_after_reload(me)
		return
	var press := i % ACTION_EVERY == 0
	_steer(me)
	match action:
		"fire":
			_hold(Bindings.FIRE, press)
		"ads":
			# Held through half the cycle: the press frame is the aim-in tick, the rest the aim held and let go.
			_hold(Bindings.AIM, i % ACTION_EVERY < ACTION_EVERY / 2 + 1)
		"reload":
			if press:
				var def: GSWeaponDef = me.arsenal.current_def()
				if def != null and def.uses_magazine():
					me.arsenal.current().magazine = 0
			_hold(Bindings.RELOAD, press)
		"draw":
			# The frame before the press goes to another slot at once; the press frame draws the weapon back.
			var weapon_slot := int(me.arsenal.catalogue.get_def(StringName(_weapon_of(_asked))).slot)
			if i % ACTION_EVERY == ACTION_EVERY - 1 and i < FRAMES - 1:
				for slot: int in me.arsenal.slots():
					if slot != weapon_slot:
						me.arsenal.equip(slot)
						break
			elif press:
				me.hold(weapon_slot)
		"sprint":
			_hold(&"gs_fps_forward", true)
			# Held all clip: sprint is a hold by default, so a press one frame in five sprinted only on those frames and the
			# carry swung between the sprint's low hang and the run's level hold (judge: carry switches every frame).
			_hold(Bindings.DASH, true)
		"jump":
			_hold(&"gs_fps_jump", press)
		"melee":
			_hold(Bindings.BASH, press)
		"crouch":
			_hold(Bindings.DUCK, i % ACTION_EVERY < ACTION_EVERY - 1)
		"lookdown", "lookdown_run":
			# The player's own legs: the view tips down at full look speed, standing or walking.
			_hold(&"gs_fps_forward", action == "lookdown_run")
			Route.look(&"gs_fps_look_down", 1.0)


## The frames after a reload ends hold fire: the base drive's bursts fired a launcher the tick its one round was counted in, so the HUD never showed
## the loaded count and read as a reload that changed nothing (rm13 launcher D1).
func _hold_after_reload(me: Node) -> void:
	var arsenal: Variant = me.get(&"arsenal") if me != null else null
	if arsenal == null:
		return
	var reloading := bool((arsenal as Object).call(&"is_reloading"))
	if reloading:
		_hold_left = RELOAD_HOLD_FRAMES
	# Also while it runs: a drive that pressed fire just before the reload ended fired as it ended.
	if reloading or _hold_left > 0:
		_hold(Bindings.FIRE, false)
	if not reloading and _hold_left > 0:
		_hold_left -= 1


func _release_inputs() -> void:
	super()
	for action: StringName in [Bindings.FIRE, Bindings.AIM, Bindings.RELOAD, Bindings.BASH]:
		_hold(action, false)
	Route.look(&"gs_fps_look_down", 0.0)


## The spectator stills' subjects (menu background): FC's players are plain Node3Ds, which the harness's physics-body search misses.
## The local player is left out: its body is drawn for its own eye only.
func _background_actors() -> Array:
	var out: Array = []
	var game: Object = client.get("game") if is_instance_valid(client) else null
	if game == null:
		return out
	var me: Object = client.get("player")
	for p: Node3D in game.players():
		if p != me and p.is_visible_in_tree() and _alive(p):
			out.append(p)
	return out


func _scene() -> String:
	return "res://game/fc.tscn"


func _default_modes() -> PackedStringArray:
	return PackedStringArray(["ffa", "tdm"])


func _default_clips() -> PackedStringArray:
	return "pistol,revolver,smg,rifle,shotgun,sniper,minigun,knife".split(",")


func _scratch() -> Variant:
	return FcPresentation.use_scratch_settings("real_match")


## Mounts the pack the way a fetched one is, so the map draws from the pack's own manifest, worlds/<id>/ and bundled models.
func _mount_pack(id: String, dir: String) -> GSResult:
	return FcImportedMaps.add_mounted(StringName(id), dir)


func _default_maps() -> PackedStringArray:
	var out := PackedStringArray()
	for id in super():
		if not id.begins_with("surf_"):
			out.append(id)
	return out


func _apply_tier(tier: String) -> void:
	if tier != "low" and tier != "high":
		return
	var wanted := LOW_TIER if tier == "low" else HIGH_TIER
	while client.get("presentation") == null or client.presentation.get("settings") == null:
		await _seconds(0.25)
	var settings: Object = client.presentation.settings
	for key: StringName in wanted:
		var res: GSResult = settings.set_value(key, wanted[key])
		if not res.ok:
			errors += 1
			printerr("real_match: %s tier setting %s refused: %s" % [tier, key, str(res.error)])
	await _seconds(1.0)


## Launcher clips (muzzle flash lasts 0.06 s, the view kick peaks soon after) are filmed a beat after the press, like a
## swing: a frame saved on the press tick never showed the flash or the kick. The wait is set before the harness reads it.
func _is_melee(me: Node, clip: String) -> bool:
	if _action_of(clip) == "melee":
		melee_wait = MELEE_WAIT
		return true
	clip = _weapon_of(clip)
	if LAUNCHER_CLIPS.has(clip):
		melee_wait = LAUNCHER_WAIT
		return true
	if (BOLT_CLIPS.has(clip) or _one_per_press(me, clip)) and _action_of(_asked) == "" and _frame_i % 9 == 0:
		melee_wait = LAUNCHER_WAIT
		return true
	# A melee weapon's swing is filmed at its widest, not at gs-game's 0.12 s.
	melee_wait = ClipRules.swing_peak_wait()
	return super(me, clip)


## Most a press frame waits for its shot to count off the magazine (state, not a guessed beat).
const SHOT_WAIT := 0.4


## On a one-per-press gun's press frame the shot is waited for (its round leaves the magazine), then [member melee_wait] films its flash
## and kick: LAUNCHER_WAIT after the press alone landed before the shot on the server tick, and the revolver's press frames showed it
## still loaded, no flash and no kick (rm13 revolver D1).
func _burst(item: String, clip: String, i: int, dir: String, me: Node) -> bool:
	if _action_of(_asked) == "" and i % 9 == 0 and _armed(me, _weapon_of(clip)):
		var weapon := _weapon_of(clip)
		if BOLT_CLIPS.has(weapon) or LAUNCHER_CLIPS.has(weapon) or _one_per_press(me, weapon):
			await _until_shot(me)
	return await super(item, clip, i, dir, me)


## Waits (at most [constant SHOT_WAIT]) until the held weapon's magazine drops below its count now; an empty or reloading gun returns at once.
func _until_shot(me: Node) -> void:
	var arsenal: Variant = me.get(&"arsenal")
	if arsenal == null or arsenal.current() == null or bool(arsenal.call(&"is_reloading")):
		return
	var before := int(arsenal.current().magazine)
	if before <= 0:
		return
	var until := Time.get_ticks_msec() + int(SHOT_WAIT * 1000.0)
	while Time.get_ticks_msec() < until and is_instance_valid(me) and arsenal.current() != null and int(arsenal.current().magazine) >= before:
		await process_frame


## A gun that fires once per press (semi): its shot is on the press frame, filmed as a bolt gun's. Saved on the press tick, the revolver's
## and the pistol's frames never showed a flash or a kick, and the next frame was 0.3 s on.
static func _one_per_press(me: Node, clip: String) -> bool:
	var arsenal: Variant = me.get(&"arsenal") if me != null else null
	if arsenal == null or (arsenal as Object).get(&"catalogue") == null:
		return false
	return ClipRules.one_per_press(arsenal.catalogue.get_def(StringName(clip)))


func _armed(me: Node, weapon: String) -> bool:
	weapon = _weapon_of(weapon)
	if _action_of(_asked) == "draw":
		return super(me, weapon)
	if not super(me, weapon):
		return false
	var held: Object = me.arsenal.current_def()
	return held != null and held.id == StringName(weapon)


func _arm(weapon: String) -> Node:
	weapon = _weapon_of(weapon)
	var me: Node = await super(weapon)
	if me == null:
		return null
	me.health.invulnerable = true
	var slot := int(me.arsenal.catalogue.get_def(StringName(weapon)).slot)
	# A re-arm mid-clip (the held weapon changed) must not give again: give() tops the reserve up by a full pool and
	# swaps in a new slot object, so the judge saw the launcher's reserve go 12 -> 24 and its loaded count stay 0 (wplc D6).
	_outside_skips_the_eye(me)
	if _carries(me, StringName(weapon)):
		_restock_thrown(me, StringName(weapon))
		_fit(me, StringName(weapon))  # a spawn-kit weapon is never given, so --fit was skipped without a word
		me.hold(slot)
		await _seconds(0.5)
		return me
	# Filmed after swaps through every slot of a full kit: the arms grew on each draw in a real match until a
	# derringer's glove filled the screen (owner frame), which a clip drawn once never showed.
	for id: StringName in SWAP_KIT:
		var _kit: GSResult = me.arsenal.give(id)
	var given: GSResult = me.arsenal.give(StringName(weapon))
	if not given.ok:
		return null
	_fit(me, StringName(weapon))
	for _round in SWAP_ROUNDS:
		for each_slot: int in me.arsenal.slots():
			me.arsenal.equip(each_slot)
			await _seconds(0.5)
	me.hold(slot)
	await _seconds(2.0)
	return me


## The behind and opponent cameras stand in for another player's eye, which never has this player's view model, first
## person cases (layer 20) or own-shadow copy (layer 19): drawn there, the first-person cases hung a body-width above the
## shoulder at twice life size.
func _outside_skips_the_eye(me: Node) -> void:
	var mask := 0xFFFFF & ~(1 << (PlayerBody.OWN_SHADOW_LAYER - 1))
	var weapons: Object = me.get(&"weapons")
	var model: Object = weapons.call(&"view_model") if weapons != null and weapons.has_method(&"view_model") else null
	var layer: int = int(model.get(&"view_layer")) if model != null and model.get(&"view_layer") != null else 20
	if layer > 0:
		mask &= ~(1 << (layer - 1))
	for cam: Camera3D in [behind_camera, opponent_camera]:
		if cam != null:
			cam.cull_mask = mask
	# The figures judge "in view" (and so whether the carry, the support hand's wrap and the finger poses run) by the
	# first-person camera alone unless these count too: the legacy capture added them, the gs-game one does not (lane B5a).
	if GSAddonApi.build_level("gs_player_char") >= 62:
		var watchers: Variant = (GSHumanoidFrames as Script).get(&"watchers")
		if watchers is Array:
			for cam: Camera3D in [behind_camera, opponent_camera]:
				if cam != null and not (watchers as Array).has(cam):
					(watchers as Array).append(cam)


## Whether [param def] is a throwable [param me] has none left of: the hand is empty until the next weapon comes up.
static func _spent(me: Node, def: GSWeaponDef) -> bool:
	return def != null and int(def.slot) == AwWeaponIds.thrown_slot() \
			and me.arsenal.ammo().count(def.ammo_type) < def.cost_per_use


## Gives a spent throwable again: the game puts it away at 0, so holding it back up filmed a grenade nobody has.
static func _restock_thrown(me: Node, weapon: StringName) -> void:
	var def: GSWeaponDef = me.arsenal.catalogue.get_def(weapon)
	if _spent(me, def):
		var _given: GSResult = me.arsenal.give(weapon)


## Whether [param me]'s arsenal already carries [param weapon] (in hand or shelved in its slot).
static func _carries(me: Node, weapon: StringName) -> bool:
	var def: GSWeaponDef = me.arsenal.catalogue.get_def(weapon)
	if def == null:
		return false
	for held: GSWeaponSlot in me.arsenal.weapons_in(int(def.slot)):
		if held != null and held.id() == weapon:
			return true
	return false


## A thrown grenade leaves the hand empty until the next one comes up, with the last one gone the arsenal holds nothing for a moment, and
## between two weapons both are out of the frame: the arms gate has no weapon to look for in any of them.
func _draws_weapon() -> bool:
	var me: Node = client.get(&"player")
	if not super() or not is_instance_valid(me) or me.arsenal == null or me.arsenal.current_def() == null:
		return false
	if _spent(me, me.arsenal.current_def()):
		return false
	var view := client.get(&"view_model") as AwViewModel
	return view == null or (view._pose.deploy_fraction() > SWAP_BOTTOM and not view._pose.thrown_out())


## Puts every --fit attachment on [param weapon] the way the server applies a player's ask; a refusal is an error.
func _fit(me: Node, weapon: StringName) -> void:
	var slot := int(me.arsenal.catalogue.get_def(weapon).slot)
	for id in fits:
		var att: GSWeaponAttachment = me.arsenal.attachments.get_attachment(StringName(id)) if me.arsenal.attachments != null else null
		var res: GSResult = GSWeaponAttachRequest.make(slot, att.mount, att.id).apply(me.arsenal) if att != null \
			else GSResult.fail(GSError.CODE_INVALID, "no attachment " + id)
		if not res.ok:
			errors += 1
			printerr("real_match: fit %s on %s refused: %s" % [id, weapon, str(res.error)])


## Each behind-right frame also prints one "real_match: figure" line (real_match_shot.sh keeps only `^REALMATCH |real_match:`): what the figure the judge looks at was doing when it was filmed
## (the weapon in the arsenal and on the world model, the carry class and stance, the support hand, crouch, speed, the wall), and
## the weapons of the other people within [constant NEAR_M]: the judge's third-person defects are read against these, not guessed.
const NEAR_M := 8.0


func _save(dir: String, tag: String, i: int, view: Viewport) -> void:
	super(dir, tag, i, view)
	if tag == "t":
		print("real_match: figure " + JSON.stringify(figure_state(client.get(&"player") as Node, _asked, i)))
	elif tag == "f":
		print("real_match: vm " + JSON.stringify(view_state(client.get(&"player") as Node, _asked, i)))


## The first-person view model's state when frame [param i] was filmed: the bolt/pump cycle (seconds in, wait, length, how far
## back), the aim fraction, a running reload sequence and the last fire interval. A cycle invisible in the match but seen in
## the lab is read from these (FC judge, shotgun D2).
static func view_state(me: Node, clip: String, i: int) -> Dictionary:
	var out := {"clip": clip, "frame": i}
	var weapons: Variant = me.get(&"weapons") if me != null else null
	var vm: Node3D = weapons.view_model() if weapons != null and weapons.has_method(&"view_model") else null
	if vm == null:
		return out
	out.merge({"visible": vm.is_visible_in_tree(), "cycle_t": snappedf(float(vm.get(&"_cycle_t")), 0.01),
		"wait": snappedf(float(vm.get(&"_cycle_wait")), 0.01), "len": snappedf(float(vm.get(&"_cycle_len")), 0.01),
		"back": snappedf(float(vm.get(&"_cycle_back")), 0.01), "cant": snappedf(float(vm.get(&"_cycle_cant")), 0.01),
		"aim": snappedf(float(vm.get(&"_aim_fraction")), 0.01), "seq": vm.get(&"_seq") != null,
		"interval": snappedf(float(vm.get(&"fire_interval")), 0.01), "replaying": bool(weapons.call(&"is_replaying")) if weapons.has_method(&"is_replaying") else false})
	# The wall response (LMG D1: a frame of bare wall with no gun): whether the drawn gun is in the world and the wall-free pass is up.
	var overlay: Variant = vm.get(&"_overlay")
	var canvas: Variant = (overlay as Object).get(&"_canvas") if overlay is Object else null
	out.merge({"clip_left": snappedf(float(vm.get(&"_clip_left")), 0.01), "overlay": canvas is CanvasItem and (canvas as CanvasItem).visible,
		"animated": vm.get(&"_animated") is Node3D and (vm.get(&"_animated") as Node3D).visible})
	if vm.has_method(&"reload_magazines_visible"):
		out["mags"] = vm.call(&"reload_magazines_visible")
	# The SMG's reload magazine (rm12 D1): where the carried magazine is drawn, as screen shares and camera depth.
	var props: Variant = vm.get(&"_props")
	var own: Variant = (props as Object).get(&"_own") if props is Object else null
	var camera := vm.get_viewport().get_camera_3d() if vm.is_inside_tree() else null
	if own is Node3D and is_instance_valid(own) and camera != null:
		var at: Vector3 = (own as Node3D).global_position
		var px := camera.unproject_position(at) / camera.get_viewport().get_visible_rect().size
		out["mag"] = [snappedf(px.x, 0.01), snappedf(px.y, 0.01), snappedf(-(camera.global_transform.affine_inverse() * at).z, 0.001), (own as Node3D).is_visible_in_tree()]
	return out


## The figure state of [param me] for one frame (also read by examples/headless_figure_fit's real-path rail check).
static func figure_state(me: Node, clip: String, i: int) -> Dictionary:
	var out := {"clip": clip, "frame": i}
	if me == null or me.get(&"figure") == null:
		return out
	var fig: Node3D = me.figure
	var carry: Object = fig.carry
	var held: Node3D = me.held
	var def: GSWeaponDef = me.arsenal.current_def() if me.arsenal != null else null
	out.merge({"weapon": str(def.id) if def != null else "", "world": str(held.equipped()) if held != null else "",
		"hold": fig.hold, "class": str(carry.style.id) if carry.style != null else "", "explicit": carry.explicit,
		"swap": snappedf(carry.swap, 0.01), "switching": carry.switching, "aim": snappedf(carry.aim, 0.01), "raised": carry.raised,
		"reload": snappedf(carry.reload, 0.01), "wall_pull": snappedf(carry.wall_pull, 0.01), "support_set": carry.support_grip.is_finite(),
		"crouch": snappedf(float(fig.crouch_amount), 0.01), "speed": snappedf(float(fig._speed), 0.1), "sprinting": fig.sprinting,
		"sprint_clip": fig._sprint_clip, "pitch": snappedf(rad_to_deg(float(fig.aim_pitch)), 1.0), "wall_hit": fig._wall_hit, "first_person": fig.first_person, "held_visible": held != null and held.is_visible_in_tree(),
		"windup": snappedf(float(me.windup), 0.01)})
	var sk: Skeleton3D = fig.skeleton()
	# The body's height state: the hips over the figure's origin against the rest pose's (a sprint lunge reads well under 0.85),
	# and what moves the drawn body (state, clip, floor lift, run-flight drop, the sprint blend, the frozen own body, the anim path).
	if sk != null and sk.find_bone("Hips") >= 0:
		var inv: Transform3D = fig.global_transform.affine_inverse()
		var hb := sk.find_bone("Hips")
		var rest := maxf((inv * (sk.global_transform * sk.get_bone_global_rest(hb))).origin.y, 0.1)
		out["hips"] = snappedf((inv * (sk.global_transform * sk.get_bone_global_pose(hb))).origin.y / rest, 0.01)
		out["knee"] = snappedf(RailDriven.lowest_knee(fig), 0.01)
	out.merge({"state": fig.state, "fig_clip": str(fig.clip), "overlay": str(fig.overlay), "floor_lift": snappedf(float(fig.floor_lift), 0.001),
		"flight_drop": snappedf(float(fig._flight_drop), 0.001), "sprint_blend": snappedf(float(fig._sprint), 0.01),
		"frozen": me.get(&"_figure_frozen"), "visible": fig.is_visible_in_tree(), "at_eye": fig.at_eye,
		"fig_y": snappedf(fig.global_position.y - (me as Node3D).global_position.y, 0.01)})
	if held != null and sk != null and held.has_method(&"_support_world"):
		var hand: Vector3 = (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.L"))).origin
		out["support_gap"] = snappedf(hand.distance_to(held._support_world()), 0.001)
		# The support hand as drawn: in view by the figure's own reckoning, its wrap weight and the middle finger's bend
		# (degrees from rest; about 100 closed round a fore-end, under 40 open): "an open flat palm" is read against these.
		var bend := sk.find_bone("Middle2.L")
		out["seen"] = fig.get(&"_st_seen")
		out["far"] = snappedf(float(fig.get(&"_st_far")), 0.1)
		out["wrap"] = snappedf(float(fig.get(&"_wrap_w")), 0.01)
		# The mesh really drawn: the bends above show only on one whose fingers are weighted to their own bones.
		var body: MeshInstance3D = fig.get(&"_mesh")
		if body != null and body.mesh != null:
			out["drawn"] = [(fig.get(&"_details") as Array).find(body.mesh), body.mesh.resource_name, body.lod_bias]
		if bend >= 0:
			out["curl_l"] = snappedf(rad_to_deg((sk.get_bone_rest(bend).basis.get_rotation_quaternion().inverse() * sk.get_bone_pose_rotation(bend)).get_angle()), 1.0)
		var m: Transform3D = fig.global_transform.affine_inverse() * held.muzzle_transform()
		out["muzzle_down"] = snappedf(rad_to_deg(asin(clampf(-(-m.basis.z).normalized().y, -1.0, 1.0))), 1.0)
		out["muzzle_y"] = snappedf(m.origin.y, 0.01)
		# Across the body too (the figure faces -Z): a tube turned back over the shoulder read level by muzzle_down alone (launcher D4).
		out["muzzle_yaw"] = snappedf(rad_to_deg(atan2(m.basis.z.x, m.basis.z.z)), 1.0)
	var near: Array = []
	var game: Object = me.get(&"game")
	if game != null:
		for id: Variant in game.player_ids():
			var other: Node3D = game.player_for(id)
			if other != null and other != me and other.global_position.distance_to((me as Node3D).global_position) < NEAR_M:
				near.append({"weapon": str(other.mirror_weapon) if other.mirrored else "", "d": snappedf(other.global_position.distance_to((me as Node3D).global_position), 0.1)})
	out["near"] = near
	out["tracers"] = live_tracers(me)
	return out


## Every tracer alive in [param me]'s tree as the frame is filmed, relative to [param me] (metres): where it starts and ends, and which
## node's shot effects drew it (the held gun's ShotFx, the rig's, a bot's): a "tracer along the floor" is read against these.
## Every case in flight too, with its drawn length: "casings oversized" is read against these.
static func live_tracers(me: Node) -> Array:
	var out: Array = []
	var base: Vector3 = (me as Node3D).global_position
	for n: Node in me.get_tree().root.find_children("*", "Node3D", true, false):
		if not n is AwShotFx:
			continue
		var ends := (n as AwShotFx).tracer_ends()
		for i in range(0, ends.size(), 2):
			var a: Vector3 = ends[i] - base
			var b: Vector3 = ends[i + 1] - base
			var row := {"by": str(n.get_parent().get_path()).get_slice("/", 4) + "/" + str(n.get_parent().name),
				"from": [snappedf(a.x, 0.01), snappedf(a.y, 0.01), snappedf(a.z, 0.01)],
				"to": [snappedf(b.x, 0.01), snappedf(b.y, 0.01), snappedf(b.z, 0.01)]}
			var who: Node = n.get_parent()
			while who != null and not (who.has_method(&"muzzle_position") and who.has_method(&"shot_aim")):
				who = who.get_parent()
			if who != null:
				var eye: Vector3 = who.call(&"muzzle_position") - base
				var feet: Vector3 = (who as Node3D).global_position - base
				row["eye"] = [snappedf(eye.x, 0.01), snappedf(eye.y, 0.01), snappedf(eye.z, 0.01)]
				row["feet_y"] = snappedf(feet.y, 0.01)
				row["pitch"] = snappedf(float(who.get(&"controller").state.pitch), 0.1)
				row["aim"] = str(who.call(&"shot_aim"))
			out.append(row)
		for shell: Dictionary in (n as AwShotFx)._shells:
			var at: Vector3 = (shell["pos"] as Vector3) - base
			var node: Node3D = shell.get("node")
			out.append({"by": str(n.get_parent().name), "case": [snappedf(at.x, 0.01), snappedf(at.y, 0.01), snappedf(at.z, 0.01)],
				"len": snappedf(node.scale.y if node != null else 0.0, 0.001), "drawn": snappedf(float(shell.get("drawn", 1.0)), 0.01),
				"age": snappedf(float(shell["age"]), 0.01)})
	return out


## The HUD's weapon name (fire-mode suffix allowed) against the drawn model: the arsenal's def for that id.
func _check_hud(item: String, weapon: String, me: Node) -> void:
	weapon = _weapon_of(weapon)
	var drawn: StringName = client.view_model.equipped() if client.view_model != null else &""
	var def: Object = me.arsenal.catalogue.get_def(drawn) if drawn != &"" else null
	var held: Object = me.arsenal.current_def()
	var hud_name: String = client.hud.ammo.weapon_name if client.hud != null and client.hud.ammo != null else ""
	var want: String = def.display_name if def != null else ""
	var ok: bool = want != "" and drawn == StringName(weapon) and held != null and held.id == StringName(weapon) \
		and hud_name.to_upper().begins_with(want.to_upper())
	if not ok:
		errors += 1
	print("REALMATCH " + JSON.stringify({"item": item, "weapon": weapon, "held": str(held.id) if held != null else "", "drawn": str(drawn),
		"drawn_name": want, "hud": hud_name, "ok": ok}))


