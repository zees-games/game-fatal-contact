extends "real_match_legacy.gd"

## The real-match avatar capture (docs/real-match-review.md "Avatars"): the shipped client playing a real map with bots, one clip per team body
## (fc-player-classes `fc_swat`, `fc_military`), item = <map>_<mode>_<tier> like the weapon capture.

const DEFAULT_BODIES := "fc_swat,fc_military"
## A standing operator, as a share of the game's own player height (FcPlayerTunables.stand_height_m(): 72 map units at 0.01905 m is
## 1.37 m, not the 1.8 m of classes.json, which is the body's nominal height before the game fits it to its world); drawn mesh bounds.
## Every FULL_EVERY-th frame of a clip is also kept as a full-resolution PNG.
const FULL_EVERY := 4
## The clip is AV_FRAMES frames AV_GAP seconds apart (the weapon capture's 12 at 0.2 s made a 14-degree step a frame, read as a jumping camera); the
## full-resolution PNGs are written after the loop, never mid-clip: each save stalled the loop and the bot ran on, which showed as a jump every FULL_EVERY frames.
const AV_FRAMES := 36
## 0: no timer, the next iteration starts on the next frame (a 0.03 s timer cost two frames at 60 fps, so a clip was sampled about every fourth rendered frame and the judge read it as a 30 fps cadence).
const AV_GAP := 0.0
## Share of the way a side camera moves toward its clear spot each frame (relative to the bot), so a spot that changes with the geometry glides.
const CAM_EASE := 0.35
const PlayerTunables := preload("../game/fc_player_tunables.gd")
const FcPlayerState := preload("../game/fc_player_state.gd")
const PlayerBody := preload("../game/fc_player_body.gd")
const HEIGHT_RANGE := Vector2(0.9, 1.3)
const ORBIT_RADIUS := 2.4
## Vertical field of view of the two outside cameras: at 2.4 m the default 75 degrees leaves a 1.4 m body a third of the frame; this fills about 60%.
const OUTSIDE_FOV := 48.0
## Close enough that the bot fills a third of the frame, so the judge can read the model.
const CHECK_FRAME := 2
## The room (metres) the lens wants clear across its view before a spot is taken at once ([method _lens_room]).
const LENS_ROOM := 1.6
const OPPONENT_DISTANCE := 3.2
## Degrees the orbit view sweeps over a clip (FRAMES frames), and the opponent view's swing each way.
const ORBIT_SWEEP := 150.0
const OPPONENT_SWING := 20.0
## Nearest a side camera comes to the bot (metres, level): nearer, the lens is in the subject's body.
const MIN_STANDOFF := 1.2
## Least open floor (metres summed over [method _room]'s 8 headings, of 8 x [constant OPPONENT_DISTANCE]) round the bot for a clip to film it.
const MIN_ROOM := 24.0
## Least clear run (metres) on any of the 8 headings: the orbit (radius [constant ORBIT_RADIUS]) must not graze a crate or wall anywhere on its sweep.
const MIN_ARC := 3.0
## Degrees a blocked side camera turns off its path to find a clear spot, nearest first.
const TURNS: Array[float] = [0.0, 15.0, -15.0, 30.0, -30.0, 50.0, -50.0, 75.0, -75.0]

var bodies: PackedStringArray = DEFAULT_BODIES.split(",")
## The side cameras' start headings (radians) for this clip and their last spots ([method _clear_spot]); NAN and INF before a clip.
var _orbit_from := NAN
var _orbit_last := Vector3.INF
var _opponent_from := NAN
var _opponent_last := Vector3.INF
var _pending_full: Array = []
var _orbit_feet := Vector3.INF
var _opponent_feet := Vector3.INF


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--bodies" and i + 1 < args.size():
			bodies = args[i + 1].split(",", false)
	if args.has("--list"):
		var pairs: Array[PackedStringArray] = []
		for body in bodies:
			pairs.append(PackedStringArray([body, "real"]))
		for line in GSGameVisualQaCapture.plan_lines("res://tools/real_match_avatars.gd", pairs):
			print(line)
		print("VISUALQA_DONE %d planned" % pairs.size())
		quit(0)
		return
	super._initialize()


func _run() -> void:
	var _scratch := FcPresentation.use_scratch_settings("real_match_avatars")
	var clips := 0
	for tier in tiers:
		for mode in modes:
			await _boot(tier)
			var picks := maps
			if picks.is_empty():
				picks = await _default_maps()
			for map_id in picks:
				var item := "%s_%s_%s" % [map_id, mode, tier]
				if not await _enter(map_id, mode):
					errors += 1
					printerr("real_match_avatars: %s did not reach a live match" % item)
					continue
				for body in bodies:
					await _avatar_clip(item, body, mode)
					clips += 1
			_no_world_guns = false
			client.queue_free()
			await process_frame
	print("VISUALQA_DONE %d clips, %d errors" % [clips, errors])
	quit(1 if errors > 0 else 0)


## True while a clip films: no weapon lies in the world. The rule above stops a dead bot's drop, but the map's own weapon points (fc_weapon_spawns) lay
## their rifles regardless and refill after a take; the judge read each as a bodiless rifle or a second rifle beside the bot. Cleared every frame.
var _no_world_guns := false


func _process(_delta: float) -> bool:
	if _no_world_guns and is_instance_valid(client) and client.game != null:
		var spawns: Variant = client.game.get(&"weapon_spawns")
		if spawns != null:
			(spawns as Node).set_physics_process(false)
		var drops: Variant = client.game.get(&"weapon_drops")
		if drops != null and (drops as GSWeaponDrops).count() > 0:
			(drops as GSWeaponDrops).clear()
	return false


## The capture's match rules: nothing hides or clutters the filmed bot, and the cameras see what a player would.
func _prepare_capture() -> void:
	# The spawn-protection bubble would hide the bot in the orbit view: no protection and no bubble for the capture.
	client.game.config.set(&"spawn_protection_sec", 0.0)
	client.game.config.set(&"spawn_protection_bubble", false)
	# A bot killed in the match leaves its rifle lying (and spinning) on the floor; in the orbit view those read as rifles floating beside the filmed bot
	# (round 10). No weapon lies in the world for the capture: the dead's guns are not the subject.
	client.game.weapon_drop_rules.enabled = false
	# With real drops off, fall_body drops the gun as a cosmetic ragdoll prop instead (gun_prop): the "floating unowned AK" of round 30.
	client.game.ragdoll_rules.weapon_drop = false
	_no_world_guns = true
	# Enemy names show only under the cursor by default; the capture cameras have none, so the tag the FFA rules lean on must be always on.
	client.game.movement_rules["enemy_name_mode"] = 2.0
	# The orbit cameras see the local player's own first-person body (legs only, upper body hidden): a legs-only second figure that no
	# other player would ever see. cl_legs off hides it for the capture.
	var _own: Variant = client.presentation.settings.set_value(GSOwnBodySetting.KEY, false)
	# The orbit cameras film the bot from 2.4 m, but the remote anim gate and present LOD judge distance and frustum from the local player's
	# camera, usually more than 8 m away (5.4 m with the crowd scale) or facing elsewhere: the clip stepped at 30/20/10 Hz and 26 of 35 sample
	# pairs repeated one pose (capture34, both bodies at 5.7 m/s). Draw the bot as a viewer at 2.4 m sees it (cl_remote_anim_gate 0, LOD off).
	FcPlayerState.anim_gate_enabled = false
	FcPlayerState.present_lod_enabled = false


## The outside cameras leave out the local player's first-person hands and gun, and its own-shadow copy, as tools/real_match.gd's do: drawn
## there, a rifle and two cut-off arms hung in the air beside the filmed bot.
func _outside_skips_own_hands(me: Node) -> void:
	if me == null:
		return
	var layer: int = me.weapons.view_model().view_layer
	var hidden := 1 << (PlayerBody.OWN_SHADOW_LAYER - 1)
	if layer > 0:
		hidden |= 1 << (layer - 1)
	for cam: Camera3D in [behind_camera, overview_camera]:
		cam.cull_mask = 0xFFFFF & ~hidden


## One body: the player put in it (a team switch in a team mode, the deal's order in a free-for-all), then FRAMES frames of the three views.
func _avatar_clip(item: String, body: String, mode: String) -> void:
	var TeamBodies: Object = preload("../game/fc_team_bodies.gd")
	_prepare_capture()
	var me: Node = await _arm("rifle")
	_outside_skips_own_hands(me)
	if me == null:
		errors += 1
		printerr("real_match_avatars: %s %s: arsenal refused the rifle" % [item, body])
		return
	if not await _wear(me, body, TeamBodies, mode):
		errors += 1
		print("AVATARMATCH " + JSON.stringify({"item": item, "asset": "fc-player-classes/" + body, "ok": false, "why": "no side or deal puts the player in %s" % body}))
		return
	await _seconds(2.0)
	me = await _arm("rifle")
	var dir := "%s/%s/_frames/%s" % [out_dir, item, body]
	DirAccess.make_dir_recursive_absolute(dir)
	var bot: Node = null
	_pending_full.clear()
	# Settle first: a figure met for the first time has stepped from where it was built (a 30 m stride), and its support arm is still reaching for the
	# rifle (frame 0 of the judge's round 4: the arm out sideways, the hand empty). The clip starts on a figure that has already been seen.
	bot = await _roomy_bot(body, null)
	if bot != null:
		_aim_orbit(bot, 0)
		_aim_opponent(bot, 0)
		await _seconds(0.6)
	_bad_hold.clear()
	_bad_reach.clear()
	for i in AV_FRAMES:
		bot = await _roomy_bot(body, bot)
		if bot == null:
			# Bots that wear it were killed or have not respawned: wait a little, the clip needs one in view.
			for _w in 40:
				await _seconds(0.25)
				bot = _find_bot(body, null)
				if bot != null:
					break
		if bot == null:
			errors += 1
			printerr("real_match_avatars: %s %s: no living bot wears it" % [item, body])
			return
		if not _armed(me, "rifle"):
			me = await _arm("rifle")
			if me == null:
				errors += 1
				return
		_hide_flashes(bot)
		await RenderingServer.frame_post_draw
		_save(dir, "f", i, root)
		_aim_orbit(bot, i)
		_aim_opponent(bot, i)
		client._set_third_person(false)
		await RenderingServer.frame_post_draw
		_save(dir, "t", i, behind_view)
		_save(dir, "o", i, overview_view)
		if i % FULL_EVERY == 0:
			_pending_full.append([i, root.get_texture().get_image(), behind_view.get_texture().get_image(), overview_view.get_texture().get_image()])
		# Checked on a frame where the bot was just found alive: after the loop it may be dead and its body hidden.
		if i == CHECK_FRAME:
			_check_avatar(item, body, mode, me, bot, TeamBodies)
		_log_support(item, body, i, bot)
		_log_legs(item, body, i, bot)
		_log_height(item, body, i, bot)
		_log_flashes(item, body, i, bot)
		if i % 12 == 0:
			_log_meshes(item, body, i, bot)
		if AV_GAP > 0.0:
			await _seconds(AV_GAP)
	# Regression check (fc_swat D1/D2): every frame of the clip holds the rifle in two hands. A frame with empty hands or a support hand off the
	# fore-end is a failed clip.
	var held_ok := _bad_hold.is_empty() and _bad_reach.is_empty()
	if not held_ok:
		errors += 1
	print("AVATARHOLD " + JSON.stringify({"item": item, "body": body, "ok": held_ok, "empty_hands_frames": _bad_hold, "support_off_frames": _bad_reach}))
	for f: Array in _pending_full:
		_save_full("%s/%s/%s_full" % [out_dir, item, body], int(f[0]), {"fp": f[1], "tp": f[2], "op": f[3]})
	_pending_full.clear()


## Full-resolution PNGs of a few frames per clip, outside _frames (which the shot tool deletes after building the sheets), so gpu.sh pulls them
## back and the judge or a person can read the model itself, not a contact-sheet thumbnail.
func _save_full(dir: String, i: int, views: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	for k in views:
		var path := "%s/%s_%03d.png" % [dir, k, i]
		if (views[k] as Image).save_png(path) != OK:
			errors += 1
			printerr("real_match_avatars: cannot save %s" % path)


## Puts the player in [param body]: the side wearing it in a team mode, else the free-for-all deal ordered so the player's id picks it. False when none does.
func _wear(me: Node, body: String, TeamBodies: Object, mode_now: String = "") -> bool:
	var game: Object = client.game
	var sides: Array = []
	for t in game.call(&"teams"):
		if not t.is_spectator:
			sides.append(t)
	print("real_match_avatars: asked for %s, game plays %s with %d playable side(s), player team %d" % [mode_now, String(game.mode.id) if game.mode != null else "?", sides.size(), int(me.team)])
	if sides.size() >= 2:
		for t in sides:
			if t.is_spectator:
				continue
			if String(TeamBodies.call(&"body_of", t.id, me.player_id, me.avatar)) == body:
				if me.team != t.id:
					var res: GSResult = client._local_team_menu.join(me.player_id, t.id, true)
					if not res.ok:
						return false
					await _seconds(1.0)
					await _live(LIVE_WAIT)
				return true
		return false
	# The deal is player_id % size over the loaded bodies in config order: rotate the list so this player lands on the body.
	var all := String(game.config.get(&"team_bodies")).split(",", false)
	var rest := PackedStringArray()
	for id in all:
		if id != body:
			rest.append(id)
	var wanted := PackedStringArray()
	var at := absi(int(me.player_id)) % maxi(1, all.size())
	for k in all.size():
		wanted.append("")
	wanted[at] = body
	var r := 0
	for k in all.size():
		if wanted[k] == "":
			wanted[k] = rest[r]
			r += 1
	game.config.set(&"team_bodies", ",".join(wanted))
	await _seconds(2.0)
	return String(TeamBodies.call(&"body_of", me.team, me.player_id, me.avatar)) == body


## A living bot wearing [param body] ([param keep] when it still does), else the one with the most open floor round it
## ([method _room]), else null. The first one found was often running along a wall, and both side cameras then framed brick.
func _find_bot(body: String, keep: Node) -> Node:
	if keep != null and is_instance_valid(keep) and keep.is_alive() and String(keep.get(&"_team_worn")).begins_with(body):
		_no_reload(keep)
		return keep   # one bot for the whole clip: a roomier one would cut the camera to another figure
	var bots: Dictionary = client.get(&"_bots")
	var best: Node = null
	var best_room := -1.0
	for id: int in bots:
		var p: Variant = bots[id]
		if p != null and is_instance_valid(p) and p.is_alive() and String(p.get(&"_team_worn")).begins_with(body) and p.get(&"figure") != null and _holds_gun(p) and _on_foot(p):
			var room := _room(p as Node3D)
			if room > best_room:
				best_room = room
				best = p
	if best != null and best.get(&"health") != null:
		best.health.invulnerable = true   # filmed bot cannot die mid-clip, so the cameras never cut to another figure
	_no_reload(best)
	return best


## The clip judges the body, not the gun's effects: a muzzle flash or tracer under the filmed bot (a shot it took at an enemy) was read as a yellow beam
## at the waist. Any node under [param bot] that can be fired and asked if it shows (the duck type GSPlayerRagdolls uses) is hidden for the frame.
func _hide_flashes(bot: Node) -> void:
	var stack: Array[Node] = [bot]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_method(&"is_showing") and n.has_method(&"fire") and n is Node3D:
			(n as Node3D).visible = false
			continue
		stack.append_array(n.get_children())


## The filmed bot never reloads mid-clip: a real match's bot empties its magazine now and then, and the reload path takes the support hand off the
## fore-end for a second or more, which the judge read as an arm held out (the intermittent defect: reload 1.0 and reach weight 0.0 on every
## flagged clip). The reload has its own clips (anim_review); the avatar clip is judged on the carried pose.
func _no_reload(bot: Node) -> void:
	var arsenal: Variant = bot.get(&"arsenal") if bot != null else null
	if arsenal == null or arsenal.current() == null:
		return
	if arsenal.is_reloading():
		arsenal.cancel_reload()
	var slot: Variant = arsenal.current()
	if slot.def != null and slot.def.uses_magazine():
		slot.magazine = slot.def.magazine
	# No grenade either: a bot that draws and lobs one is HOLD_NONE by design (empty hands), which the judge read as the dropped-gun defect.
	var thrown: Variant = arsenal.slot_at(AwWeaponIds.thrown_slot())
	if thrown != null and thrown.def != null:
		if thrown.def.uses_magazine():
			thrown.magazine = 0
		elif thrown.def.uses_ammo():
			# A frag paid from the reserve pool, not a magazine: cap29's bot still drew one (frames 23-35, rifle gone from the hands).
			arsenal.ammo().set_count(thrown.def.ammo_type, 0)
		if thrown.def.uses_ammo() and thrown.def.infinite_reserve:
			printerr("real_match_avatars: the thrown slot has an infinite reserve; the filmed bot may still draw a grenade")


## Waits (up to about 15 s) for [param bot] to stand where the level leaves [constant MIN_ROOM] clear round it, else a roomier bot: a bot pressed into
## a corridor or against a pillar was filmed from above or from behind brick, and read as a wall-run pose. Returns the bot to film (null if none lives).
func _roomy_bot(body: String, bot: Node) -> Node:
	var cur: Node = _find_bot(body, bot)
	if cur != null and cur == bot:
		return cur
	for _w in 30:
		if cur != null and _on_foot(cur) and _room(cur as Node3D) >= MIN_ROOM:
			break
		await _seconds(0.5)
		cur = _find_bot(body, null)
	return cur


## Whether [param bot] has a weapon in hand: a bot just respawned is filmed with empty hands and its rifle on the floor, which the judge reads as a missing gun.
func _holds_gun(bot: Node) -> bool:
	var arsenal: Variant = bot.get(&"arsenal")
	return arsenal != null and arsenal.current_def() != null


## Whether [param bot] is standing and off the wall (a crouching or sliding bot is filmed only when the pose is the subject, not the clip's run): a wall-run rolls the body onto the wall, and the judge reads that on its side, legs out and rifle hanging, as a broken pose.
func _on_foot(bot: Node) -> bool:
	var fig: Variant = bot.get(&"figure")
	if fig == null:
		return true
	var motion: Dictionary = fig.get(&"_motion")
	return not bool(motion.get("wall_running", false)) and not bool(motion.get("crouched", false)) and not bool(motion.get("sliding", false)) and float(motion.get("crouch", 0.0)) < 0.2


## How much of a ring [constant OPPONENT_DISTANCE] round [param bot]'s chest the level leaves clear (metres summed over 8 headings).
func _room(bot: Node3D) -> float:
	var space := root.world_3d.direct_space_state
	var mask: int = client._level_mask()
	var chest := bot.global_position + Vector3(0.0, 1.1, 0.0)
	var total := 0.0
	var tight := false
	for k in 8:
		var h := TAU * float(k) / 8.0
		var run := minf(GSCameraProbe.clear_length(space, chest, chest + Vector3(sin(h), 0.0, cos(h)) * OPPONENT_DISTANCE, 0.3, mask), OPPONENT_DISTANCE)
		tight = tight or run < MIN_ARC
		total += run
	return total * 0.5 if tight else total


## A camera spot around [param centre] at [param radius]/[param height] that a sphere swept from [param from] reaches without touching the level (the
## player's own level mask), so the lens is never in a wall.
func _clear_spot(centre: Vector3, heading: float, radius: float, height: float, from: Vector3, last: Vector3) -> Vector3:
	const SIZE := 0.3
	const MARGIN := 0.15
	var space := root.world_3d.direct_space_state
	var mask: int = client._level_mask()
	var best := Vector3.INF
	var best_cost := INF
	for shrink: float in [1.0, 0.8, 0.6]:
		for turn: float in TURNS:
			var h := heading + deg_to_rad(turn)
			var at: Vector3 = centre + Vector3(sin(h), 0.0, cos(h)) * radius * shrink + Vector3(0.0, height, 0.0)
			var length := from.distance_to(at)
			var reach := GSCameraProbe.clear_length(space, from, at, SIZE, mask)
			var spot := at if reach >= length - 0.01 else from + (at - from).normalized() * maxf(reach - MARGIN, 0.0)
			if Vector2(spot.x - centre.x, spot.z - centre.z).length() < MIN_STANDOFF or GSCameraProbe.is_inside(space, spot, SIZE, mask):
				continue
			# The first full-length spot wins; else the one that stays nearest the asked path (turn and shrink both cost).
			var lens_open := _lens_room(space, spot, centre + Vector3(0.0, height * 0.6, 0.0), mask)
			if spot == at and shrink == 1.0 and lens_open >= LENS_ROOM:
				return at
			# A pillar a hand from the lens fills the frame (the judge's "40-60% of the frame"): the less room the view cone has, the dearer the spot.
			var cost := absf(turn) / 30.0 + (1.0 - shrink) * 4.0 + (at.distance_to(spot) * 2.0) + maxf(LENS_ROOM - lens_open, 0.0) * 4.0
			if cost < best_cost:
				best_cost = cost
				best = spot
	if best != Vector3.INF:
		return best
	# Nothing round the bot is clear: the last spot while the bot is still far enough from it (the bot walked on toward it, and a
	# 0.5 m close-up of its cap read as a missing body), else straight above it, which a wall beside it cannot block.
	if last.is_finite() and Vector2(last.x - centre.x, last.z - centre.z).length() >= MIN_STANDOFF:
		return last
	var above := centre + Vector3(0.0, height + MIN_STANDOFF * 2.0, 0.0)
	return from + (above - from).normalized() * maxf(GSCameraProbe.clear_length(space, from, above, SIZE, mask) - MARGIN, 0.0)


## The least free run (metres) of five sweeps from [param spot] across the view toward [param target], fanned 35 degrees each way: how much room the
## lens has before level geometry fills its frame.
func _lens_room(space: PhysicsDirectSpaceState3D, spot: Vector3, target: Vector3, mask: int) -> float:
	var dir := (target - spot).normalized()
	var least := INF
	for yaw: float in [-35.0, -17.0, 0.0, 17.0, 35.0]:
		var d := dir.rotated(Vector3.UP, deg_to_rad(yaw))
		least = minf(least, GSCameraProbe.clear_length(space, spot, spot + d * minf(LENS_ROOM * 2.0, spot.distance_to(target)), 0.15, mask))
	return least


## The heading (radians, as the side cameras use it: the camera stands at (sin h, cos h) round the bot) of the spot straight in front of [param bot]'s drawn
## figure. The figure's own basis, not the node's yaw: the body is turned by the aim and the look, and a bot's node can face elsewhere.
func _front_heading(bot: Node) -> float:
	var fig: Variant = bot.get(&"figure")
	var basis: Basis = (fig as Node3D).global_basis if fig is Node3D else (bot as Node3D).global_basis
	var fwd := -basis.z
	return atan2(fwd.x, fwd.z)


## The orbit view: a steady sweep round the bot, full body. The path is fixed in the world from the clip's first frame (centred on the bot's side then),
## [constant ORBIT_SWEEP] degrees over the clip at one height, so it moves a few degrees a frame; turning with the bot's own yaw and bob
## by sin(frame) would jump every frame.
func _aim_orbit(bot: Node, i: int) -> void:
	var feet: Vector3 = (bot as Node3D).global_position
	var chest := feet + Vector3(0.0, 1.0, 0.0)
	if i == 0 or not is_finite(_orbit_from):
		# Centred on the bot's side: from near its back round to near its front (the opponent view has the front).
		_orbit_from = _front_heading(bot) - PI * 0.5
		_orbit_last = Vector3.INF
	var heading := _orbit_from - deg_to_rad(ORBIT_SWEEP * 0.5) + deg_to_rad(ORBIT_SWEEP) * float(i) / float(maxi(AV_FRAMES - 1, 1))
	_orbit_last = _eased(feet, _orbit_feet, _clear_spot(feet, heading, ORBIT_RADIUS, 1.35, chest, _orbit_last), _orbit_last, chest)
	_orbit_feet = feet
	behind_camera.fov = OUTSIDE_FOV
	behind_camera.global_position = _orbit_last
	behind_camera.look_at(chest)


## [param target] eased from [param last] in the bot's frame (the bot runs, so world positions would drag): a spot the geometry moves jumps never more than
## [constant CAM_EASE] of the way a frame. The eased spot is kept only when it is clear of the level, else the target stands.
func _eased(feet: Vector3, prev_feet: Vector3, target: Vector3, last: Vector3, chest: Vector3) -> Vector3:
	if not last.is_finite():
		return target
	# [param last] is a world spot from the previous frame; the bot has moved since, so ease its offset from the bot, not the position.
	var rel := (last - prev_feet).lerp(target - feet, CAM_EASE)
	var spot := feet + rel
	var space := root.world_3d.direct_space_state
	var mask: int = client._level_mask()
	if Vector2(rel.x, rel.z).length() < MIN_STANDOFF or GSCameraProbe.is_inside(space, spot, 0.3, mask) or GSCameraProbe.clear_length(space, chest, spot, 0.3, mask) < chest.distance_to(spot) - 0.01:
		return target
	return spot


## The opponent view: in front of the bot's figure (its facing each frame), eye height, [constant OPPONENT_DISTANCE] away, swinging
## slowly [constant OPPONENT_SWING] degrees each way over the clip (it was a new angle and distance every frame).
func _aim_opponent(bot: Node, i: int) -> void:
	var feet: Vector3 = (bot as Node3D).global_position
	var chest := feet + Vector3(0.0, 1.1, 0.0)
	if i == 0 or not is_finite(_opponent_from):
		_opponent_last = Vector3.INF
	# Follows the figure's facing every frame: a bot that turns away mid-clip (it walks, it is shot at) otherwise leaves the camera behind it.
	_opponent_from = _front_heading(bot)
	var heading := _opponent_from + deg_to_rad(OPPONENT_SWING) * sin(TAU * float(i) / float(maxi(AV_FRAMES - 1, 1)))
	overview_camera.far = 400.0
	overview_camera.fov = OUTSIDE_FOV
	_opponent_last = _eased(feet, _opponent_feet, _clear_spot(feet, heading, OPPONENT_DISTANCE, 1.6, chest, _opponent_last), _opponent_last, chest)
	_opponent_feet = feet
	overview_camera.global_position = _opponent_last
	overview_camera.look_at(chest)


## The AVATARMATCH line: HUD side against drawn body, textures, height, upright. Counts an error on any mismatch.
func _check_avatar(item: String, body: String, mode: String, me: Node, bot: Node, TeamBodies: Object) -> void:
	var game: Object = client.game
	var team_name := ""
	var colour := ""
	if game != null and bot != null:
		var def: Variant = game.call(&"team_def", int(bot.team))
		if def != null:
			team_name = String(def.display_name)
			colour = (def.colour as Color).to_html(false)
	var hud_weapon: String = client.hud.ammo.weapon_name if client.hud != null and client.hud.ammo != null else ""
	var mine := String(me.get(&"_team_worn")) if me != null and is_instance_valid(me) else ""
	var worn := String(bot.get(&"_team_worn")) if bot != null and is_instance_valid(bot) else ""
	var expect := String(TeamBodies.call(&"wear_key", int(bot.team), int(bot.player_id), bot.avatar)) if bot != null and is_instance_valid(bot) else ""
	var meshes := 0
	var flat := 0
	var flat_names: Array[String] = []
	var box := AABB()
	var first := true
	var upright := -2.0
	var diag := ""
	if bot != null and is_instance_valid(bot) and bot.body_mesh != null:
		for node: Node in bot.body_mesh.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi.mesh == null or not mi.is_visible_in_tree():
				continue
			# The gun in the hand is the weapon pack's art (flat sight metal is its own); this judges the people's body.
			var gun: Node = bot.get(&"held")
			if gun != null and is_instance_valid(gun) and gun.is_ancestor_of(mi):
				continue
			meshes += 1
			for s in mi.mesh.get_surface_count():
				if _is_flat(mi.get_active_material(s)):
					flat += 1
					flat_names.append("%s/%d:%s" % [mi.get_path_to(bot.body_mesh), s, mi.get_active_material(s)])
			var b := mi.global_transform * mi.get_aabb()
			box = b if first else box.merge(b)
			first = false
		var fig: Node3D = bot.get(&"figure")
		upright = fig.global_transform.basis.y.y if fig != null else -2.0
		if fig != null:
			var mdl: Variant = fig.get(&"_model")
			diag = "fig_height=%s model_scale=%s fig_scale=%s crouch=%s" % [fig.get(&"height"), (mdl.global_transform.basis.get_scale() if mdl != null else "none"), fig.global_transform.basis.get_scale(), bot.get(&"crouched")]
			var carry: Variant = fig.get(&"carry")
			diag += " carry=%s hold=%s" % [JSON.stringify(carry.describe()) if carry != null else "none", fig.get(&"hold")]
			diag += " clip=%s overlay=%s seen=%s" % [fig.get(&"clip"), fig.get(&"overlay"), fig.get(&"_step_seen")]
	var height := box.size.y
	var feet_off := absf(box.position.y - float((bot as Node3D).global_position.y)) if bot != null and is_instance_valid(bot) else 9.0
	var stand: float = PlayerTunables.stand_height_m()
	var ok := worn.begins_with(body) and worn == expect and mine.begins_with(body) and meshes > 0 and flat == 0 \
		and height >= HEIGHT_RANGE.x * stand and height <= HEIGHT_RANGE.y * stand and upright > 0.9 and feet_off < 0.35 and hud_weapon != ""
	if not ok:
		errors += 1
	print("AVATARMATCH " + JSON.stringify({"item": item, "asset": "fc-player-classes/" + body, "mode": mode, "team": team_name, "team_colour": colour,
		"worn": worn, "expected": expect, "player_worn": mine, "meshes": meshes, "flat_materials": flat, "flat_at": flat_names, "height_m": snappedf(height, 0.01),
		"feet_offset_m": snappedf(feet_off, 0.01), "upright": snappedf(upright, 0.01), "diag": diag, "hud_weapon": hud_weapon, "ok": ok}))


## Frames of the running clip whose figure held no gun (empty hands) or whose support hand was off the fore-end of a two-handed carry.
var _bad_hold: Array[int] = []
var _bad_reach: Array[int] = []
const SUPPORT_OFF_M := 0.25


## One AVATARSUP line a frame: where the filmed bot's support hand is against the fore-end it was sent to, and the weights that drive it
## (the empty-palm arm: a stale or far grip, or a weight that fell off). Metres on the figure's own scale.
func _log_support(item: String, body: String, i: int, bot: Node) -> void:
	var fig: Variant = bot.get(&"figure") if bot != null and is_instance_valid(bot) else null
	if fig == null:
		return
	var sk: Skeleton3D = fig.skeleton()
	# Middle1's joint is the wrist: the hand is judged from the palm, the point the figure seats on the grip (GSHumanoidFigure.PALM_SEAT).
	var hb := sk.find_bone("Middle1.L")
	var wrist: Vector3 = sk.get_bone_global_pose(hb).origin if hb >= 0 else Vector3.INF
	var knuckles := sk.get_bone_children(hb) if hb >= 0 else PackedInt32Array()
	var hand := wrist
	if not knuckles.is_empty():
		hand = sk.get_bone_global_pose(hb) * (sk.get_bone_pose_position(knuckles[0]) * GSHumanoidFigure.PALM_SEAT)
	var carry: Variant = fig.carry
	var grip: Vector3 = carry.support_grip
	var target: Variant = fig.call(&"_support_target") if grip.is_finite() or fig.support_point.is_finite() else null
	# Only a gun in hand owes a two-hand hold: a bot holding a frag or a knife (thrown or melee slot) carries none by design.
	var held_def: Variant = bot.arsenal.current_def() if bot.get(&"arsenal") != null else null
	var gun_in_hand: bool = held_def != null and held_def.slot != AwWeaponIds.SLOT_MELEE and held_def.slot != AwWeaponIds.thrown_slot()
	# The hold alone is not a gun: a body whose model was never built carried its arms round nothing and passed.
	var drawn: bool = bot.get(&"held") != null and bool(bot.held.describe()["has_model"])
	if gun_in_hand and (not drawn or int(bot.get(&"_figure_hold_kind")) != 1 or bool(bot.get(&"_figure_hold_wait"))):
		_bad_hold.append(i)
	elif carry.style != null and carry.style.two_handed and grip.is_finite() and hand.is_finite() and hand.distance_to(grip) > SUPPORT_OFF_M:
		_bad_reach.append(i)
	print("AVATARSUP " + JSON.stringify({"item": item, "body": body, "i": i, "clip": str(fig.get(&"clip")), "seen": fig.get(&"_step_seen"),
		"far": snappedf(float(fig.get(&"_step_distance")), 0.1), "step": fig.get(&"anim_step"), "sw": snappedf(float(fig.get(&"_support_weight")), 0.01),
		"expl": carry.explicit, "two_h": (carry.style != null and carry.style.two_handed), "cid": (str(carry.style.id) if carry.style != null else ""), "rw": snappedf(float(fig.call(&"_reach_weight")), 0.01), "cw": snappedf(float(carry.weight), 0.01), "reload": snappedf(float(carry.reload), 0.01),
		"sprint": snappedf(float(fig.get(&"_sprint")), 0.01), "aim": snappedf(float(carry.aim), 0.01), "wall": snappedf(float(carry.wall_pull), 0.01),
		"wall_hit": fig.get(&"_wall_hit"), "state": fig.get(&"state"), "grip_ok": grip.is_finite(), "sp_ok": fig.support_point.is_finite(),
		"eased": carry.eased, "hand_to_target": snappedf(hand.distance_to(target), 0.001) if target is Vector3 and hand.is_finite() and target.is_finite() else -1.0,
		"hand_to_grip": snappedf(hand.distance_to(grip), 0.001) if grip.is_finite() and hand.is_finite() else -1.0,
		"sp_shoulder": snappedf(sk.global_transform.origin.distance_to(fig.support_point), 0.001) if fig.support_point.is_finite() else -1.0,
		"sp_vs_grip_world": snappedf((sk.global_transform * grip).distance_to(fig.support_point), 0.001) if grip.is_finite() and fig.support_point.is_finite() else -1.0,
		"arm_len": snappedf(sk.get_bone_global_pose(sk.find_bone("UpperArm.L")).origin.distance_to(wrist) * sk.global_transform.basis.get_scale().x, 0.001) if hb >= 0 else -1.0,
		"sp_to_shoulder": snappedf((sk.global_transform * sk.get_bone_global_pose(sk.find_bone("UpperArm.L")).origin).distance_to(fig.support_point), 0.001) if fig.support_point.is_finite() else -1.0,
		"scale": str(sk.global_transform.basis.get_scale()), "wm": _wm_probe(bot, fig),
		"fig_yaw": snappedf(rad_to_deg((fig as Node3D).global_rotation.y), 0.1), "gun_yaw": _gun_yaw(bot), "gun_pitch": _gun_pitch(bot)}))


## The drawn gun's barrel heading and pitch in degrees (muzzle -Z), so a gun turning against a still body (the carry snap) is a number.
func _gun_yaw(bot: Node) -> float:
	var held: Variant = bot.get(&"held")
	if held == null or not held.has_method(&"muzzle_transform"):
		return 999.0
	var f: Vector3 = -(held.call(&"muzzle_transform") as Transform3D).basis.z
	return snappedf(rad_to_deg(atan2(-f.x, -f.z)), 0.1)


func _gun_pitch(bot: Node) -> float:
	var held: Variant = bot.get(&"held")
	if held == null or not held.has_method(&"muzzle_transform"):
		return 999.0
	var f: Vector3 = -(held.call(&"muzzle_transform") as Transform3D).basis.z.normalized()
	return snappedf(rad_to_deg(asin(clampf(f.y, -1.0, 1.0))), 0.1)


## One AVATARFLASH line a frame: every muzzle flash showing within 4 m of the filmed bot (the pool's shared ring as well as any under a body), as its
## height over the bot's feet and its distance to the bot's drawn muzzle and to the nearest other bot's, so a flash left at the shins (fc_swat D2) is a
## number and its shooter is known. "held_vis" and "has_model": whether the gun the flash belongs to is drawn.
func _log_flashes(item: String, body: String, i: int, bot: Node) -> void:
	if bot == null or not is_instance_valid(bot):
		return
	var held: Variant = bot.get(&"held")
	if held == null:
		return
	var feet := (bot as Node3D).global_position
	var muzzle: Vector3 = (held.call(&"muzzle_transform") as Transform3D).origin
	var others: Array[Vector3] = []
	var bots: Dictionary = client.get(&"_bots")
	for id: int in bots:
		var p: Variant = bots[id]
		if p != null and is_instance_valid(p) and p != bot and p.get(&"held") != null and (p as Node3D).global_position.distance_to(feet) < 8.0:
			others.append((p.get(&"held").call(&"muzzle_transform") as Transform3D).origin)
	var flashes: Array = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_method(&"is_showing") and n.has_method(&"fire") and n is Node3D:
			if bool(n.call(&"is_showing")) and (n as Node3D).global_position.distance_to(feet) < 4.0:
				var at := (n as Node3D).global_position
				var near_other := INF
				for o in others:
					near_other = minf(near_other, at.distance_to(o))
				flashes.append({"h": snappedf(at.y - feet.y, 0.01), "to_muzzle": snappedf(at.distance_to(muzzle), 0.01), "to_other": snappedf(near_other, 0.01) if near_other < INF else -1.0,
					"vis": (n as Node3D).is_visible_in_tree(), "mine": bot.is_ancestor_of(n), "path": str(n.get_path()).right(48)})
			continue
		stack.append_array(n.get_children())
	var head_h := -1.0
	var fig: Variant = bot.get(&"figure")
	if fig != null:
		var sk: Skeleton3D = fig.skeleton()
		var hb := sk.find_bone("Head")
		if hb >= 0:
			head_h = snappedf((sk.global_transform * sk.get_bone_global_pose(hb).origin).y - feet.y, 0.01)
	var gun_h := -1.0
	var weapon: Variant = held.get(&"_weapon")
	if weapon is Node3D:
		gun_h = snappedf((weapon as Node3D).global_position.y - feet.y, 0.01)
	print("AVATARFLASH " + JSON.stringify({"item": item, "body": body, "i": i, "muzzle_h": snappedf(muzzle.y - feet.y, 0.01), "held_h": snappedf((held as Node3D).global_position.y - feet.y, 0.01),
		"gun_h": gun_h, "head_h": head_h, "held_vis": (held as Node3D).is_visible_in_tree(),
		"has_model": held.get(&"_weapon") != null, "eq": str(held.call(&"equipped")), "flashes": flashes}))


## One AVATARLEG line a frame: the filmed bot's hip height over its ankles, the knee angles and the ankles' spread, as shares of the head's height over
## the floor, so a stride that sits the hips at knee height or splits the legs is a number (a stand is hip about 0.25, spread 0.19).
func _log_legs(item: String, body: String, i: int, bot: Node) -> void:
	var fig: Variant = bot.get(&"figure") if bot != null and is_instance_valid(bot) else null
	if fig == null:
		return
	var sk: Skeleton3D = fig.skeleton()
	var w := sk.global_transform
	var bones: Dictionary = {}
	for n in ["UpperLeg.L", "UpperLeg.R", "LowerLeg.L", "LowerLeg.R", "Foot.L", "Foot.R", "Head"]:
		var b := sk.find_bone(n)
		if b < 0:
			return
		bones[n] = w * sk.get_bone_global_pose(b).origin
	var feet_y := minf((bones["Foot.L"] as Vector3).y, (bones["Foot.R"] as Vector3).y)
	var tall := maxf((bones["Head"] as Vector3).y - feet_y, 0.01)
	var hip := (((bones["UpperLeg.L"] as Vector3).y + (bones["UpperLeg.R"] as Vector3).y) * 0.5 - feet_y) / tall
	var knees: Array[float] = []
	for side in ["L", "R"]:
		var a: Vector3 = bones["UpperLeg." + side]
		var k: Vector3 = bones["LowerLeg." + side]
		# The drawn ankle is the shin's end (the floor IK bends the leg and leaves the Foot control where the clip put it: measured at the Foot bone a
		# planted leg read 94 degrees where it drew 137).
		var lower := sk.find_bone("LowerLeg." + side)
		var f: Vector3 = w * sk.get_bone_global_pose(lower) * (sk.get_bone_global_rest(lower).affine_inverse() * sk.get_bone_global_rest(sk.find_bone("Foot." + side)).origin)
		knees.append(snappedf(rad_to_deg((a - k).angle_to(f - k)), 1.0))
	# Knee splay (the knees' distance across the pelvis over the hips': the legs are turned toward the way it moves, so across is the hips' own line,
	# not the skeleton's x) and each foot's toe as yaw from the pelvis's forward and pitch, so a frog squat or a boot turned out or flat is a number per frame.
	var at: Dictionary = {}
	for n in ["UpperLeg.L", "UpperLeg.R", "LowerLeg.L", "LowerLeg.R", "Foot.L", "Foot.R"]:
		at[n] = sk.get_bone_global_pose(sk.find_bone(n))
	var across: Vector3 = (at["UpperLeg.L"] as Transform3D).origin - (at["UpperLeg.R"] as Transform3D).origin
	across.y = 0.0
	var rest_across := sk.get_bone_global_rest(sk.find_bone("UpperLeg.L")).origin - sk.get_bone_global_rest(sk.find_bone("UpperLeg.R")).origin
	var ahead := Vector3.UP.cross(across).normalized() * signf(Vector3.UP.cross(rest_across).z)
	var hip_w := maxf(across.length(), 0.001)
	var knee_w := absf(((at["LowerLeg.L"] as Transform3D).origin - (at["LowerLeg.R"] as Transform3D).origin).dot(across / hip_w))
	var toes: Array = []
	for side in ["L", "R"]:
		var b := sk.find_bone("Foot." + side)
		var toe: Vector3 = ((at["Foot." + side] as Transform3D).basis * sk.get_bone_global_rest(b).basis.inverse() * Vector3(0, 0, 1)).normalized()
		var out := toe.dot(across / hip_w) * (1.0 if side == "L" else -1.0)
		toes.append([snappedf(rad_to_deg(atan2(out, toe.dot(ahead))), 1.0), snappedf(rad_to_deg(asin(clampf(toe.y, -1.0, 1.0))), 1.0)])
	print("AVATARLEG " + JSON.stringify({"splay": snappedf(knee_w / hip_w, 0.01), "toes": toes, "item": item, "body": body, "i": i, "clip": str(fig.get(&"clip")), "crouch": snappedf(float(fig.get(&"crouch_amount")), 0.01), "speed": snappedf(float(fig.get(&"_st_speed")), 0.1), "hip": snappedf(hip, 0.001), "knees": knees,
		"spread": snappedf((bones["Foot.L"] as Vector3).distance_to(bones["Foot.R"]) / tall, 0.001), "tall_m": snappedf(tall, 0.01),
		"hold": int(bot.get(&"_figure_hold_kind")), "wait": bool(bot.get(&"_figure_hold_wait")), "slot": int(bot.arsenal.current_slot()) if bot.get(&"arsenal") != null else -1}))


## One AVATARPOP line a frame: the bot's node and figure height against the floor under them and the lower boot, so a vertical pop or floating boots is a
## number, and a jump or a stair is told apart from a drawing fault. Metres.
func _log_height(item: String, body: String, i: int, bot: Node) -> void:
	var fig: Variant = bot.get(&"figure") if bot != null and is_instance_valid(bot) else null
	if fig == null:
		return
	var at: Vector3 = (bot as Node3D).global_position
	var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.6, at + Vector3.DOWN * 4.0, client._level_mask())
	var hit: Dictionary = root.world_3d.direct_space_state.intersect_ray(ray)
	var sk: Skeleton3D = fig.skeleton()
	var boot := INF
	var shoe := INF
	for side in ["L", "R"]:
		var lower := sk.find_bone("LowerLeg." + side)
		var foot := sk.find_bone("Foot." + side)
		if lower < 0 or foot < 0:
			return
		var ankle: Vector3 = sk.global_transform * sk.get_bone_global_pose(lower) * (sk.get_bone_global_rest(lower).affine_inverse() * sk.get_bone_global_rest(foot).origin)
		boot = minf(boot, ankle.y)
		# The shoe is skinned to the Foot bone, an IK control off the root: it can sit apart from the shin's end.
		shoe = minf(shoe, (sk.global_transform * sk.get_bone_global_pose(foot).origin).y)
	var state: Variant = bot.controller.state
	print("AVATARPOP " + JSON.stringify({"item": item, "body": body, "i": i, "bot": str(bot.name), "t": Time.get_ticks_msec(),
		"x": snappedf(at.x, 0.01), "y": snappedf(at.y, 0.001), "z": snappedf(at.z, 0.01), "fig_y": snappedf((fig as Node3D).global_position.y - at.y, 0.001),
		"floor": snappedf(at.y - (hit["position"] as Vector3).y, 0.001) if not hit.is_empty() else -99.0, "boot": snappedf(boot - at.y, 0.001), "shoe": snappedf(shoe - at.y, 0.001),
		"grounded": state.is_grounded(), "vy": snappedf(state.velocity.y, 0.01), "clip": str(fig.get(&"clip"))}))


## One AVATARMESH line now and then: every drawn mesh under the filmed bot but its skinned body, with its box and its distance to each hand,
## so a stray object in a hand (a second gun, a dropped magazine, a dress part) is named rather than guessed at from a frame.
func _log_meshes(item: String, body: String, i: int, bot: Node) -> void:
	var fig: Variant = bot.get(&"figure") if bot != null and is_instance_valid(bot) else null
	if fig == null:
		return
	var sk: Skeleton3D = fig.skeleton()
	var hands: Array[Vector3] = []
	for n: String in ["Middle1.L", "Middle1.R"]:
		var b := sk.find_bone(n)
		hands.append(sk.global_transform * sk.get_bone_global_pose(b).origin if b >= 0 else Vector3.INF)
	var rows: Array = []
	var stack: Array[Node] = [bot]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if not (n is GeometryInstance3D) or n == fig.mesh():
			continue
		var g := n as GeometryInstance3D
		if not g.is_visible_in_tree():
			continue
		var box: AABB = g.global_transform * g.get_aabb()
		var mid := box.get_center()
		rows.append({"path": str(bot.get_path_to(g)).right(90), "cls": g.get_class(), "size": str(box.size.snapped(Vector3.ONE * 0.01)),
			"to_l": snappedf(mid.distance_to(hands[0]), 0.01) if hands[0].is_finite() else -1.0, "to_r": snappedf(mid.distance_to(hands[1]), 0.01) if hands[1].is_finite() else -1.0})
	print("AVATARMESH " + JSON.stringify({"item": item, "body": body, "i": i, "rows": rows}))


## Whether [param mat] draws one plain colour: no texture of any kind (an albedo texture, or a texture uniform of a shader material).
func _is_flat(mat: Material) -> bool:
	if mat == null:
		return true
	if mat is BaseMaterial3D:
		var b := mat as BaseMaterial3D
		return b.albedo_texture == null and not b.vertex_color_use_as_albedo
	if mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		if sm.shader == null:
			return true
		for u: Dictionary in sm.shader.get_shader_uniform_list():
			if sm.get_shader_parameter(u["name"]) is Texture2D:
				return false
		return true
	return false


## Drawn meshes under the held gun: how many are visible in the tree, their combined box in metres, and the gun root's world scale. A gun that
## "exists and is visible" yet draws nothing has none, an empty box or a zero scale.
func _mesh_probe(weapon: Variant) -> Dictionary:
	if weapon == null or not is_instance_valid(weapon):
		return {"n": -1}
	var shown := 0
	var total := 0
	var box := AABB()
	var first := true
	var stack: Array[Node] = [weapon]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			total += 1
			var m := n as MeshInstance3D
			if m.is_visible_in_tree() and m.mesh != null:
				shown += 1
				var b: AABB = m.global_transform * m.get_aabb()
				box = b if first else box.merge(b)
				first = false
		for c in n.get_children():
			stack.append(c)
	return {"n": total, "shown": shown, "size": str(box.size.snapped(Vector3.ONE * 0.01)), "scale": str((weapon as Node3D).global_basis.get_scale().snapped(Vector3.ONE * 0.01))}


func _wm_probe(bot: Node, fig: Variant) -> Dictionary:
	var stack: Array[Node] = [bot]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.has_method(&"_support_world") and n.get(&"_holder") != null:
			var w: Vector3 = n.call(&"_support_world")
			var lsp: Vector3 = n.get(&"_support_local")
			var sk: Skeleton3D = fig.skeleton()
			var hand: Vector3 = sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Middle1.L")).origin
			var gunhand: Vector3 = (n.get(&"_holder") as Node3D).global_position
			return {"fore_to_sp": snappedf(w.distance_to(fig.support_point), 0.001) if fig.support_point.is_finite() else -1.0,
				"fore_to_hand": snappedf(w.distance_to(hand), 0.001), "holder_to_hand": snappedf(gunhand.distance_to(hand), 0.001),
				"lsp": str(lsp), "two": n.get(&"_two_art"), "has": n.get(&"_weapon") != null, "vis": (n.get(&"_weapon") as Node3D).is_visible_in_tree() if n.get(&"_weapon") != null else false, "dfr": n.get(&"_deferred"), "ticks": n.call(&"is_ticking"), "parked": n.get(&"_parked"), "thin": bot.get(&"_held_thin"), "mesh": _mesh_probe(n.get(&"_weapon")), "path": str(n.get_path()).right(60)}
		for c in n.get_children():
			stack.append(c)
	return {}

