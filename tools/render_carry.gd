extends SceneTree

## Other players' guns as the carry draws them: the offline client with its bots, a few bots each followed from the side and from the front for a
## while (running, shooting, and a reload forced part way), every frame logged with what the carry was doing.

const _Weapons := preload("render_weapons.gd")
const ClipRules := preload("fc_clip_rules.gd")

const FcPresentation := preload("../game/fc_presentation.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const OUT_DIR := "screenshots/carry"
const EVERY := 0.15
## The lab spreads its frames over about one breath (GSHumanoidSecondary, 3.8 s): at 0.15 s six frames showed under a
## quarter of it and the idle carry read as frozen, two frames alike (FC carry judge).
const LAB_EVERY := 0.65
## Seconds between frames of a lab reload, so six cover a 2 s one.
const RELOAD_EVERY := 0.3
const MOVE_SPAN := 2.0
const SIZE := Vector2i(480, 480)
## The follow cameras' distance from the bot, the share of the way they move toward their place each frame, how far in
## front of a wall they stop, and the nearest they come.
const CAM_DIST := 2.4
const CAM_EASE := 0.35
const CAM_CLEAR := 0.3
const CAM_MIN := 0.8
## The lab's camera distance: far enough for the whole figure, boots to helmet, in the 45 degree frame.
const LAB_DIST := 3.0
## `--hand 1`: the lab's cameras look at the firing hand through this field of view (degrees), its fingers a few hundred pixels.
const HAND_FOV := 8.0

const FcTeamBodies := preload("../game/fc_team_bodies.gd")

var client: Node = null
var _bots := 3
var _frames := 24
var _weapons: PackedStringArray = []
var _sprint := false
var _crouch := false
var _dist := CAM_DIST
var _crest: StringName = &""
var _lab := false
var _hand_close := false
var _dist_set := false
var _lab_at: Variant = null
## `--reload 1` (with `--lab 1`): every bot reloads while the frames are taken; `--move 1`: it walks forward, put back every
## [constant MOVE_SPAN] metres with its speed kept.
var _reload := false
var _move := false
## `--stock 1`: no team body is worn, so every bot is drawn as its stock library avatar.
var _stock := false


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size() - 1:
		match args[i]:
			"--bots":
				_bots = int(args[i + 1])
			"--frames":
				_frames = int(args[i + 1])
			"--weapon":
				_weapons = args[i + 1].split(",", false)
				_bots = _weapons.size()
			"--sprint":
				_sprint = int(args[i + 1]) != 0
			"--dist":
				_dist = float(args[i + 1])
				_dist_set = true
			"--reload":
				_reload = int(args[i + 1]) != 0
			"--stock":
				_stock = int(args[i + 1]) != 0
			"--move":
				_move = int(args[i + 1]) != 0
			"--lab":
				_lab = int(args[i + 1]) != 0
			"--hand":
				_hand_close = int(args[i + 1]) != 0
			"--crouch":
				_crouch = int(args[i + 1]) != 0
			"--crest":
				_crest = StringName("fc_crest_" + args[i + 1])
			"--carry":
				(AwWorldModel as Script).set(&"person_carry", int(args[i + 1]) != 0)
	preload("../game/fc_weapon_roles.gd").ensure()
	if _weapons.size() == 1 and _weapons[0] == "all":
		_weapons = PackedStringArray(ClipRules.weapon_ids())
		_bots = _weapons.size()
	if args.has("--list"):
		var pairs: Array[PackedStringArray] = []
		for id in _weapons:
			pairs.append(PackedStringArray([id, "tp_carry"]))
		for line in GSGameVisualQaCapture.plan_lines("res://tools/render_carry.gd", pairs):
			print(line)
		print("VISUALQA_DONE %d planned" % pairs.size())
		quit(0 if not pairs.is_empty() else 2)
		return
	if _lab and not _dist_set:
		_dist = LAB_DIST
	var _scratch := FcPresentation.use_scratch_settings("render_carry")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	root.add_child(client)
	_run.call_deferred()


func _wait(sec: float) -> void:
	await create_timer(sec).timeout


func _view() -> Camera3D:
	var vp := SubViewport.new()
	vp.size = SIZE
	vp.world_3d = root.world_3d
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var cam := Camera3D.new()
	cam.fov = 45.0
	vp.add_child(cam)
	cam.current = true
	# A figure measures its distance and whether it is seen from the main camera and these watchers; without this the support hand,
	# carry and fingers are drawn at the far LOD for a bot 25 m from the local player, however close the lab camera.
	GSHumanoidFrames.watchers.append(cam)
	return cam


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	for i in 600:
		await _wait(0.1)
		var p: Object = client.get("player")
		var g: Object = client.get("game")
		if p != null and g != null and p.is_alive() and g.match_node != null and g.match_node.state == GSMatch.State.LIVE:
			break
	await _wait(4.0)
	var me = client.get("player")
	# The bots are held invulnerable for the shot; with the spawn bubble on that draws a blue sphere round every one of them.
	var cfg: Variant = client.get("game").get(&"config")
	if cfg != null:
		cfg.set(&"spawn_protection_bubble", false)
	_protect()
	var side := _view()
	var front := _view()
	var quarter := _view()
	if _lab:
		var env := _lab_environment()
		for cam in [side, front, quarter]:
			(cam as Camera3D).environment = env
	if _stock:
		((FcTeamBodies as Script).get(&"_bodies") as Array).fill(&"")
		await _wait(2.5)
	var done := 0
	var eligible: Array = client.get("game").players().filter(func(p: Object) -> bool:
		return p != me and p.held != null and p.held.equipped() != &"" and p.get(&"figure") != null)
	# More weapons asked for than there are bots (`all`): the bots take turns.
	var shots := _bots if not _weapons.is_empty() else mini(_bots, eligible.size())
	while done < shots and not eligible.is_empty():
		var bot: Object = eligible[done % eligible.size()]
		var want := StringName(_weapons[done]) if done < _weapons.size() else &""
		done += 1
		bot.health.invulnerable = true
		if _lab:
			_lab_at = null
			_stage_lab(bot)
			if want != &"" and bot.held.equipped() != want:
				_hand(bot, want)  # drawn before the settle, so the first frame is not the draw
			await _wait(2.5)  # the pose settles on the standing carry before the first frame
		if _crest != &"":
			_wear_crest(bot)
		if _reload:
			_force_reload(bot)
		for n in _frames:
			if not is_instance_valid(bot) or not bot.is_alive() or bot.figure == null:
				print("CARRY ", bot.name, " frame ", n, " gone")
				break
			await _wait((RELOAD_EVERY if _reload else LAB_EVERY) if _lab else EVERY)
			_protect()
			if not is_instance_valid(bot) or bot.figure == null:
				break
			if want != &"" and bot.held.equipped() != want and not _hand(bot, want):
				push_error("render_carry: %s cannot hold %s" % [bot.name, want])
				break
			if _lab:
				_stage_lab(bot)
			if n == _frames / 2 and not _lab:
				print("CARRY ", bot.name, " reload forced: ", bot.arsenal.begin_reload(Engine.get_physics_frames()))
			await _shoot(bot, side, front, quarter, n, want)
	print("CARRY bots=", done, " person_carry=", (AwWorldModel as Script).get(&"person_carry"))
	quit()


## The lab cameras' own copy of the map's environment, judged for the weapon and the hands rather than the map's mood: no screen-space
## occlusion, reflection or indirect light (their noise speckles the floor and shades the inside of a box as a dark block behind the
## figure), and no fog or glow (the milky haze).
func _lab_environment() -> Environment:
	var base: Environment = root.world_3d.environment if root.world_3d != null else null
	if base == null:
		for n in root.find_children("*", "WorldEnvironment", true, false):
			base = (n as WorldEnvironment).environment
			if base != null:
				break
	var env: Environment = base.duplicate() if base != null else Environment.new()
	env.ssao_enabled = false
	env.ssil_enabled = false
	env.ssr_enabled = false
	env.sdfgi_enabled = false
	env.fog_enabled = false
	env.volumetric_fog_enabled = false
	env.glow_enabled = false
	# The map's own filmic curve and white point stay (a higher white point flattens it further); the haze is lifted with a
	# little less sky ambient and more contrast.
	env.ambient_light_energy *= 0.8
	env.adjustment_enabled = true
	env.adjustment_contrast = maxf(env.adjustment_contrast, 1.0) * 1.06
	# The floor's lone bright texels (specular sparkle at 480 px) read as speckle: the lab's views are multisampled and smoothed
	# like a game frame.
	for vp in root.find_children("*", "SubViewport", false, false):
		(vp as SubViewport).msaa_3d = Viewport.MSAA_4X
		(vp as SubViewport).screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	# Two soft shadowless fills, nearly level so the floor gets little of them, from in front and behind the bots (they stand at
	# yaw 0): under the map's sun alone the dark kit and gun went to pure black on the shaded side.
	for along: float in [1.0, -1.0]:
		var fill := DirectionalLight3D.new()
		fill.name = "LabFill"
		fill.light_energy = 0.35
		fill.shadow_enabled = false
		fill.light_specular = 0.0
		root.add_child(fill)
		fill.global_basis = Basis.looking_at(Vector3(0.3 * along, -0.15, along).normalized())
	env.adjustment_saturation = maxf(env.adjustment_saturation, 1.0) * 1.08
	print("LABENV tonemap=%d white=%.2f exposure=%.2f ambient=%.2f contrast=%.2f" % [env.tonemap_mode, env.tonemap_white, env.tonemap_exposure, env.ambient_light_energy, env.adjustment_contrast])
	return env


## One frame of [param bot]: the three cameras follow it, then each view is saved and the carry state printed.
func _shoot(bot: Object, side: Camera3D, front: Camera3D, quarter: Camera3D, n: int, want: StringName = &"") -> void:
	var figure: Node3D = bot.figure
	if _crouch:
		bot.controller.state.crouch_fraction = 1.0  # held crouched for the shot (a crest on a crouching head)
	if _sprint:
		figure.set(&"_sprint", 1.0)  # held at a full sprint for the shot (a sprint's own pose: the port arms, the folded bipod)
	var facing := -figure.global_basis.z
	facing.y = 0.0
	facing = facing.normalized() if facing.length() > 0.01 else Vector3.FORWARD
	var right := facing.cross(Vector3.UP)
	var at := figure.global_position + Vector3.UP * 0.8
	var first := n == 0
	var snap := first or _lab
	if _lab:
		# The lab's three cameras are the rubric's three: the opponent's eye (standing 4 m off at head height, 35 degrees off the muzzle line:
		# `quarter`, the first image of every still), a teammate behind-right (`side`) and the opponent straight in front (`front`).
		_follow(quarter, at + Vector3.UP * 0.3, at + (facing * 0.82 + right * 0.57) * _dist * 1.15 + Vector3.UP * 0.9, snap)
		_follow(side, at, at + (right - facing * 0.45).normalized() * _dist + Vector3.UP * 0.2, snap)
		_follow(front, at, at + facing * _dist + Vector3.UP * 0.6, snap)
		if _hand_close:
			var sk_hand := figure.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
			var palm := sk_hand.global_transform * sk_hand.get_bone_global_pose(sk_hand.find_bone("Middle1.R")).origin
			for cam: Camera3D in [side, front, quarter]:
				cam.fov = HAND_FOV
				cam.look_at(palm, Vector3.UP)
	else:
		_follow(side, at, at + right * _dist + Vector3.UP * 0.2, snap)
		_follow(front, at, at + facing * _dist + Vector3.UP * 0.2, snap)
		_follow(quarter, at, at + (facing + right).normalized() * _dist + Vector3.UP * 0.4, snap)
	# A third person shot every third frame, drawn the frame it is fired (a flash lives 0.06 s), so the sheets show the muzzle flash.
	if n % 3 == 1 and not _lab:
		var held := figure.find_child("*WorldModel*", true, false)
		if held == null:
			for c in figure.find_children("*", "Node3D", true, false):
				if c.has_method(&"on_fired") and c.has_method(&"muzzle_transform"):
					held = c
					break
		if held != null:
			held.on_fired()
	# Placed just before the draw, so a running bot is still in frame.
	await process_frame
	await RenderingServer.frame_post_draw
	var label := String(want) if want != &"" else String(bot.name).to_snake_case()
	var tag := "%s/%s_%%s_%02d.png" % [OUT_DIR, label, n]
	side.get_viewport().get_texture().get_image().save_png(tag % "side")
	front.get_viewport().get_texture().get_image().save_png(tag % "front")
	quarter.get_viewport().get_texture().get_image().save_png(tag % "quarter")
	var carry: Variant = figure.get(&"carry")
	var bip := figure.find_child("bipod", true, false) as Node3D
	print("BIPOD %s %02d sprint_raw=%.2f bipod=%s" % [bot.name, n, float(figure.get(&"sprint_raw")), str(bip.transform.basis.get_euler()) if bip != null else "none"])
	# How far the support hand ends from its point (the weapon's fore-end, else the carry's fallback): the judge saw a hand
	# short of the fore-end when the point was out of the arm's reach.
	var sp: Variant = figure.get(&"support_point")
	var sk: Skeleton3D = null
	for c in figure.find_children("*", "Skeleton3D", true, false):
		sk = c
		break
	if sk != null and carry != null and sp is Vector3 and not (sp as Vector3).is_finite():
		sp = sk.global_transform * carry.support_grip
	if sk != null and sp is Vector3 and (sp as Vector3).is_finite() and sk.find_bone("Middle1.L") >= 0:
		var at_hand := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.L")).origin
		print("SUPPORT %s %02d gap=%.3f m" % [bot.name, n, at_hand.distance_to(sp)])
	if sk != null and sk.find_bone("Head") >= 0:
		_print_heights(bot, figure, sk, n)
	# The gun itself: a shot with the hands posed and no weapon drawn must say why, and one off the hand by how far.
	var gun: Node3D = bot.held
	var meshes := gun.find_children("*", "MeshInstance3D", true, false)
	var drawn := meshes.filter(func(m: Node) -> bool: return (m as MeshInstance3D).is_visible_in_tree())
	var box := AABB()
	for m: MeshInstance3D in drawn:
		var b: AABB = m.global_transform * m.get_aabb()
		box = b if box.size == Vector3.ZERO else box.merge(b)
	var off := -1.0
	if sk != null and sk.find_bone("Middle1.R") >= 0 and not drawn.is_empty():
		var palm := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.R")).origin
		off = palm.distance_to(palm.clamp(box.position, box.end))
	print("GUN %s shown=%s meshes=%d drawn=%d size=%s off_hand=%.3f m parent=%s" % [label, gun.is_visible_in_tree(), meshes.size(), drawn.size(), box.size, off, gun.get_parent().get_path()])
	print("CARRY %s %02d held=%s speed=%.1f crouch=%.2f pitch=%.0f reloading=%s carry=%s" % [bot.name, n, bot.held.equipped(),
		bot.controller.state.horizontal_speed(), bot.controller.state.crouch_fraction, bot.controller.state.pitch, bot.arsenal.is_reloading(), carry.describe() if carry != null else {}])


## The lab's stage: every bot scripted with empty move and fire commands (stands still, no trigger), every other player hidden,
## and [param bot] held where it first stood, at yaw 0 and level pitch. Asked again each frame (a bot that respawns has no flag).
func _stage_lab(bot: Object) -> void:
	for p in client.get("game").players():
		if p == null or p == client.get("player"):
			continue
		p.set_meta(&"bot_scripted", true)
		p.set_meta(&"bot_move", GSFpsCommand.new())
		p.set_meta(&"bot_fire", GSWeaponCommand.new())
		if p is Node3D:
			(p as Node3D).visible = p == bot
	if _lab_at == null:
		_lab_at = bot.global_position + Vector3.UP * 0.02
		bot.controller.teleport(_lab_at, 0.0, 0.0)
	if _move:
		(bot.get_meta(&"bot_move") as GSFpsCommand).move = Vector2(0.0, -1.0)
		if bot.global_position.distance_to(_lab_at) > MOVE_SPAN:
			var velocity: Vector3 = bot.controller.state.velocity
			bot.controller.teleport(_lab_at, 0.0, 0.0)
			bot.controller.state.velocity = velocity
	else:
		bot.controller.teleport(_lab_at, 0.0, 0.0)
	_clear_lab_debris(bot)


## The lab's clean floor and walls: bullet-hole decals gone and any dropped gun hidden (the bots' earlier weapon swaps leave one on the floor), so the stills show the carry alone.
func _clear_lab_debris(bot: Object) -> void:
	var blood := (Engine.get_main_loop() as SceneTree).root.find_child("Blood", true, false) as Node3D
	if blood != null:
		blood.visible = false
	for d in (Engine.get_main_loop() as SceneTree).root.find_children("*", "Decal", true, false):
		(d as Node3D).visible = false
	for fx in (Engine.get_main_loop() as SceneTree).root.find_children("*", "", true, false):
		if fx.has_method(&"decal_count") and fx.has_method(&"clear"):
			fx.call(&"clear")
	var near: Vector3 = _lab_at if _lab_at != null else Vector3.ZERO
	var shade := (Engine.get_main_loop() as SceneTree).root.find_child("ContactShade", true, false) as Node3D
	if shade != null:
		shade.visible = false
	for fxname in ["ShotFx", "FxPool", "KillerShotFx", "Tracers", "WeaponDrops"]:
		for f in (Engine.get_main_loop() as SceneTree).root.find_children(fxname, "", true, false):
			if f is Node3D:
				(f as Node3D).visible = false
			elif f is CanvasItem:
				(f as CanvasItem).visible = false
			else:
				for c in f.get_children():
					if c is Node3D:
						(c as Node3D).visible = false
	for m in (Engine.get_main_loop() as SceneTree).root.find_children("Mesh", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.get_parent() == null or not String(mi.get_parent().name).begins_with("Box"):
			continue
		var box: AABB = mi.global_transform * mi.get_aabb()
		var c := near.clamp(box.position, box.end)
		if c.distance_to(near) < 6.0:
			(mi.get_parent() as Node3D).visible = false
	for n in (Engine.get_main_loop() as SceneTree).root.find_children("*", "Node3D", true, false):
		var node := n as Node3D
		if node.global_position.distance_to(near) > 6.0 or bot.is_ancestor_of(node) or node.is_ancestor_of(bot) or node == bot:
			continue
		var low := String(node.name).to_lower()
		if low.contains("pickup") or low.contains("dropped") or low.contains("drop"):
			node.visible = false
			print("LABHIDE ", node.get_path(), " ", node.get_class())


## Moves [param cam] toward [param want] (looking at [param at]) a share of the way per frame, so a bot turning on the spot
## swings the follow camera round instead of cutting it to the other side, and pulls it in front of any wall between it
## and the bot, so no ledge is sliced by the near plane across the body. [param snap] places it outright (a new bot).
func _follow(cam: Camera3D, at: Vector3, want: Vector3, snap: bool) -> void:
	var to := want if snap else cam.global_position.lerp(want, CAM_EASE)
	var game: Object = client.get("game")
	var trace: Variant = game.combat.trace if game != null and game.combat != null else null
	var off := to - at
	var dist := off.length()
	if trace != null and dist > 0.01:
		var hit: GSHitbox.Hit = trace.ray(at, off / dist, dist + CAM_CLEAR)
		if hit != null and hit.ok():
			to = at + off / dist * maxf(at.distance_to(hit.point) - CAM_CLEAR, CAM_MIN)
	cam.global_position = to
	cam.look_at(at, Vector3.UP)


## Starts a reload on an emptied magazine. A weapon with no magazine says so and is shot as it is.
func _force_reload(bot: Object) -> void:
	var slot: GSWeaponSlot = bot.arsenal.current()
	if slot != null:
		slot.magazine = 0
	print("CARRY ", bot.name, " ", slot.def.id if slot != null else &"none", " reload forced: ", bot.arsenal.begin_reload(Engine.get_physics_frames()))


## The firing palm and the support palm over the feet, and the head bone's height, so a gun at the face reads as a number.
func _print_heights(bot: Object, figure: Node3D, sk: Skeleton3D, n: int) -> void:
	var at := func(bone: String) -> Vector3:
		return sk.global_transform * sk.get_bone_global_pose(sk.find_bone(bone)).origin
	var feet := figure.global_position.y
	var right: Vector3 = at.call("Middle1.R")
	var left: Vector3 = at.call("Middle1.L")
	var head: Vector3 = at.call("Head")
	print("HEIGHT %s %02d reloading=%s gun=%.2f support=%.2f head=%.2f hands_apart=%.2f" % [bot.held.equipped(), n, bot.arsenal.is_reloading(),
		right.y - feet, left.y - feet, head.y - feet, right.distance_to(left)])


## Every player invulnerable, so the bots do not shoot the followed one out of the shot (a marksman dropped at frame 0 before this). Asked again each frame: a bot that joins or respawns has no flag.
func _protect() -> void:
	for p in client.get("game").players():
		if p != null and p.health != null:
			p.health.invulnerable = true


## Gives (full) and equips `id` on `bot`. False if the catalogue has no such weapon.
func _hand(bot: Object, id: StringName) -> bool:
	var def: GSWeaponDef = bot.arsenal.catalogue.get_def(id)
	if def == null:
		return false
	var _given = bot.arsenal.give(id)
	# Instant, so a bot switching back between frames does not leave the views on a holster.
	_Weapons._bring_up(bot.arsenal, def.slot)
	return true


## Puts crest `_crest` on `bot` as its avatar would wear it (the crown mount, the level flag FcPlayer reads), in place of any it has.
func _wear_crest(bot: Object) -> void:
	var avatar := FcAvatars.stock_avatar(StringName(bot.name))
	avatar.set_part(FcAvatars.SLOT_CREST, _crest)
	var crest := FcAvatars.crest_of(avatar)
	var crown: Node3D = bot.figure.attachment(&"crest")
	if crest == null or crown == null:
		push_error("render_carry: no crest %s or crown mount" % _crest)
		return
	var old: Variant = bot.get(&"_crest")
	if is_instance_valid(old):
		(old as Node).free()
	crown.add_child(crest)
	bot.set(&"_crest", crest)
	bot.set(&"_crest_level", bool(crest.get_meta(&"level", false)))

