extends GSGameCheckSuite
## The first-person arms hold the gun as it is drawn: for every weapon, at the hip, down the sights, looking up and
## down, running into a wall and through every reload frame, each hand reaches its grip point (within REACH_M of the
## arms' own palm offset), that point lands on the drawn grip's pixel, and exactly one set of arms is shown.
##   godot --headless --path . res://examples/headless_viewarms.tscn
## `-- --shard wN` plays every SHARDS-th weapon of the sorted catalogue (N of SHARDS); `-- --merge LOG...` holds that
## every shard's log is there and that together they entered one section per weapon.

const FcPresentation := preload("../game/fc_presentation.gd")
const FcViewArms := preload("../game/fc_view_arms.gd")
const HipHold := preload("res://addons/fc_weapons/view/aw_hip_hold.gd")
const ViewarmsMatch := preload("viewarms_match.gd")
const ViewarmsSize := preload("viewarms_size.gd")
const ViewarmsScreen := preload("viewarms_screen.gd")
const ClipRules := preload("../tools/fc_clip_rules.gd")

const SHARDS := 4
## The catalogue size (the merge has no booted client to count it from): add a weapon and the merge says so.
const WEAPONS := 27

## Metres a hand may sit from its target: the IK lands exactly when the target is in reach. The sniper's aim holds the grip 0.06 m
## from the shoulder, inside the arm's folded minimum (the clamp in the arms node keeps the elbow from collapsing), so it stops
## 0.030 to 0.034 m short; a hand further than 4 cm is a real miss.
# A drawn arm (both bones, shoulder to wrist) never grows past this in any phase. Measured 2026-12-04: 0.52 to 1.25 m
# across weapons (the rifles aiming, the minigun, marksman and the derringer reload are the long ones: the owner's "stretched arms"); the ceiling is
# the worst seen today, so it catches new stretch and must come DOWN as the arm rig is fixed (see the Nightly item).
const ARM_CHAIN_MAX_M := 1.30
## The arms figure's world scale (its skeleton's own fit to a registered body's height left out).
const SKELETON_SCALE_MAX := 1.15

const REACH_M := 0.04
## Pixels the hand target may sit from the drawn grip on screen.
const PIXEL_PX := 2.0
## Farthest the hip hold sits from the eye (metres); the far, small gun of a full depth comp was 1.2 to 1.6.
const HOLD_FAR_M := 1.0
## Seconds the reload key is held for the arsenal to begin a reload (the reload itself then runs to its end).
const RELOAD_BEGIN_S := 5.0
const PHASES := ["hip", "aim", "look down", "look up", "run into the wall", "reload"]
## The two-handed sidearms: at the hip the support hand's knuckles sit no higher on screen than the firing hand's (metres up the
## view, camera space) plus this. The stock pistol support pose pointed its fingers down the grip, so the wrist rode up beside
## the slide and the back of a closed fist covered the gun (FC judge, real_match 2026-12-11: "mitten" support hands on the
## pistol, machine pistol and revolver). The machine pistol has a front grip ahead of its trigger guard, its middle 0.03 m
## above the pistol grip's: its support hand holds it in the fore grip's pose (palm in, thumb up), not the pistol's wrap.
const SIDEARMS: Array[StringName] = [&"pistol", &"revolver"]
const SUPPORT_RISE_M := 0.01
## The big two-handed launchers: at the hip the drawn gun covers no more of a 16:9 frame than its ADS rules' `hip_cover`
## (the budget `AwHipHold.covered` fits it to and fc-weapons' aw_selftest_hip_cover holds), measured the same way (the
## model's cached box, clipped to the frame), and lands where the hip hold planned it ([method _check_gun_on_screen]).
## The quad launcher drew 45% wide (weapon-polish judge round 1, D2). A first draft summed every mesh's own box unclipped
## (1.24-1.78 of the frame at the row's scale 0.4, against a planned 0.41 x 0.49) while the fit measured the model's box
## clipped: no row could satisfy both. Its grip hand drew below the frame (y 1.03 at `hip_fit_grip_y` 0.88) while the
## model's origin sat 0.06 above the grip socket; fc-weapons re-origined it at the socket (2026-12-15), so the quad is in
## SCREEN_RELOADS too.
const LAUNCHERS: Array[StringName] = [&"quad_launcher"]
## How far (0..1 of the frame) the drawn gun's box may sit from the hip hold's planned box at rest.
const PLAN_SLACK := 0.03
## The firing hand's wrap ([method _check_firing_wrap]): tip distance from the handle's line (metres, world), and the
## least cosines of fingers to barrel and palm to the gun's side.
const WRAP_TIP_M := 0.035
const WRAP_ALONG := 0.5
const WRAP_PALM := 0.5
## A stock-wrist firing hand (FcViewArms kind `sniper`: the marksman and the sniper) points its fingers down and forward
## round the wrist's underside by design (GSViewHandPoses `_sniper_wrist`, fingers (0, -0.9, 0.45)), so it is held to a
## lower along-the-barrel cosine and its tips may close under the wrist's line instead of to its left.
const WRAP_ALONG_WRIST := 0.35
const WRAP_LEFT_WRIST_M := -0.01
## The firing hand on the drawn gun ([method _check_mesh_contact]): the most a closed fingertip or the palm may sit off the
## weapon's own mesh (metres). The wrap check measures against the grip socket, which the rows place; this one against the
## triangles the eye sees (weapon-prod-gate-1 C). The revolver's gloves wrapped a socket left of its handle (judge rev4).
const CONTACT_M := 0.02
## The knife's fist closes on its handle: palm and the middle and ring tips within this of the knife's mesh, seen from the eye
## at the arms' drawn depth (footage-1217 seg1 #9, seg3 #16: the knife floated with no hand round it).
const KNIFE_GRIP_M := 0.035
## The knife's fist shows on the frame: at least this share of its own height above the frame's bottom edge. In the
## footage-1217 real match it began at 0.96 of the height and ran off it, a glove sliver with the knife floating above.
const KNIFE_FIST_SHOWN := 0.75
## The least the drawn weapon travels over a sprint (camera-local), so a stride shows on every weapon.
const SPRINT_SWING_M := 0.01
## The least angle between the knife's handle (toward its pommel) and the forearm, in space and on the frame. The 1217
## footage measured 8 degrees on the frame (the handle in line with the sleeve). The frame's limit is lower: a blade
## leaning toward the screen centre (the 1218 judge: "held straight up like a candle") points the pommel down
## and to the right, the sleeve's way on the frame, while it still crosses the palm in space.
const KNIFE_OFF_ARM_DEG := 45.0
const KNIFE_OFF_ARM_FRAME_DEG := 25.0
## The least the knife's blade leans from upright toward the screen centre, on the frame.
## How far across the 16:9 frame (0-1) the knife's tip has moved when the capture films a swing: 0.16 read as one pose (1218 D1).
const KNIFE_SWING_FRAME := 0.2
const KNIFE_LEAN_DEG := 8.0
## The shipped knife's handle (fc-weapons tools/build_thrown_melee.py): its pommel end, its axis, and the guard
## 0.126 m up it; the index finger closes no further than KNIFE_GUARD_GAP_M below the guard.
const KNIFE_POMMEL := Vector3(0.0, -0.083, 0.052)
const KNIFE_AXIS := Vector3(0.0, 0.8678, -0.4970)
const KNIFE_GUARD_T := 0.126
## Where the ribbed grip starts above the pommel cap (the cap's height).
const KNIFE_GRIP_FROM_T := 0.014
const KNIFE_GUARD_GAP_M := 0.03
## The most ribbed grip left bare below the little finger: the fist spans about 0.045 of the 0.112 grip, so the
## index at the guard leaves about 0.04 below; footage-1217 showed most of the grip and the pommel below the glove.
const KNIFE_POMMEL_BARE_M := 0.045
## The ability prompts (C and Space) on a 1280x720 frame of the 1217 knife real match, 16:9 view units: the blade
## ran up behind them. Grown by 0.01 for the sway a still frame does not draw.
const ABILITY_PROMPTS := Rect2(1003.0 / 1280.0 - 0.01, 318.0 / 720.0 - 0.01, 127.0 / 1280.0 + 0.02, 67.0 / 720.0 + 0.02)
## Guns whose hip hands stay left of the HUD's right column and above the bottom edge (ViewarmsScreen.on_screen).
## footage-1217 real match: the minigun's trigger hand sat under the weapon slots and the ammo panel.
const HIP_CLEAR_OF_HUD: Array[StringName] = [&"minigun", &"knife", &"machine_pistol", &"marksman"]
## How far past the column a gun's hip hand may still reach. The minigun holds its rear housing off the eye, so its muzzle
## cannot rise and its grip cannot move further left without canting the bore past the selftest's heavy slope (38 degrees)
## or drawing it shorter than its 0.23 floor: its trigger hand went from x 0.87-0.96 to 0.83-0.91 (hip_fit_clear 0.12 -> 0.07),
## its centre left of the column. The rest is the straightening on Nightly fc-weapons-visual-refill-b.
const HIP_HUD_SLACK := {&"minigun": 0.05}
## The support hand on a two-handed gun ([method _check_support_contact]): the most its palm's centre may sit off the mesh.
const SUPPORT_CONTACT_M := 0.03
## A cupped support hand: its palm may sit this far off when its middle and index tips are within SUPPORT_TIP_M of the mesh.
const SUPPORT_CUPPED_M := 0.04
const SUPPORT_TIP_M := 0.005
## The launchers whose hands stay on screen (ViewarmsScreen) at the hip and on every reload frame: the rocket launcher's
## support hand reached for a point ahead of its muzzle, off the frame, and popped back clamped (weapon-polish judge D1).
const SCREEN_RELOADS: Array[StringName] = [&"launcher", &"quad_launcher"]
## How far the drawn muzzle point may sit off the gun's mesh or behind its frontmost point (world metres).
const MUZZLE_M := 0.03
## A rotary gun's muzzle point is the spin axis at the front of its barrel ring, the centre the tracers leave from, with no
## mesh on it: it may sit off the mesh by up to the ring's inner radius (world metres; the minigun's is 0.030).
const ROTARY: Array[StringName] = [&"minigun"]
const MUZZLE_ROTARY_M := 0.04
const FRONT_GRIP_SIDEARMS: Array[StringName] = [&"machine_pistol"]
## Long guns and the machine pistol whose firing hand is held to the sidearms' wrap, mesh contact and handle loop.
const WRAPPED_LONG: Array[StringName] = [&"rifle", &"smg", &"lmg", &"machine_pistol", &"battle_rifle", &"burst_rifle", &"marksman", &"minigun"]
## The handle trace, in the gun model's own metres (the drawn gun is scaled, unevenly, to its depth): slices this thick, at
## most this many below the grip point, each slice's vertices within this far (across the gun) of the slice above's centre.
const HANDLE_STEP := 0.008
const HANDLE_SLICES := 12
const HANDLE_R := 0.03

var _client: Node = null
var _entered := 0
var _finished := 0
var _sections := 0
## The eye last frame: a respawn or round reset moves it metres, and the arms follow a frame later.
var _last_eye := Vector3.ZERO
var _scratch_dir := ""


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	if GSGameShardArgs.is_merge():
		_merge.call_deferred()
		return
	# One settings directory per process: user:// is shared by every run on this machine, and a second run wiping or
	# rewriting a shared directory re-binds the keys mid-run (a held reload key then drops).
	_scratch_dir = FcPresentation.use_scratch_settings("headless_viewarms")
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	_run.call_deferred()


func _merge() -> void:
	var logs := GSGameShardArgs.merge_logs()
	var missing := GSGameShardArgs.missing(logs)
	_check(logs.size() == SHARDS and missing.is_empty(), "every shard's log is there (%d logs)" % logs.size(), "missing %s" % [missing])
	var weapons := WEAPONS
	var entered := GSGameShardArgs.sections_entered(logs)
	_check(entered == weapons, "the shards entered one section per weapon (%d of %d)" % [entered, weapons])
	_report_sections(1, 1, 1)


func _run() -> void:
	print("game-fatal-contact: the first-person arms hold every weapon where it is drawn")
	if not await _until(func() -> bool: return _client.get("player") != null and _client.get("view_arms") != null, 30.0):
		_check(false, "the offline client arms its player")
		_report_sections(0, 0, 1)
		return
	ViewarmsMatch.hold(_client)
	# What a player sees starts when the loading cover lifts: under it the gate holds the player frozen and the
	# first equip's arms are still settling, which is not drawn. The cover now also waits for the weapon models.
	if not await _until(func() -> bool: return bool(_client.call(&"is_ready_to_show")), 60.0):
		_check(false, "the loading cover lifts")
		_report_sections(0, 0, 1)
		return
	_check_models_warmed()
	# The match is held (ViewarmsMatch): a warmup's or a match's end re-arms everybody with the default loadout.
	var settled: bool = await _until(func() -> bool: return ViewarmsMatch.settled(_client) and _holding(), 30.0)
	_check(settled, "the match is held in warmup or a live round before the first weapon (its end re-arms everybody)", "match state %d" % ViewarmsMatch.state(_client))
	var me = _client.get("player")
	me.health.invulnerable = true
	var ids: Array = AwWeaponCatalogue.table().keys()
	ids.sort()
	var shard := GSGameShardArgs.shard()
	var play: Array = []
	for i in ids.size():
		if (shard == "" or shard == "w%d" % (i % SHARDS)) and (_only().is_empty() or _only().has(String(ids[i]))):
			play.append(ids[i])
	_sections = play.size()
	for id: StringName in play:
		await _weapon(me, id)
	_drop_scratch()
	_report_sections(_entered, _finished, _sections)


func _drop_scratch() -> void:
	var abs_dir := ProjectSettings.globalize_path(_scratch_dir)
	for f in DirAccess.get_files_at(abs_dir):
		var _gone := DirAccess.remove_absolute(abs_dir.path_join(f))
	var _removed := DirAccess.remove_absolute(abs_dir)


## The first equip of any gun after the cover lifts reads no model file: every model the art table names was loaded
## under the cover (the prewarm in FcClient), so equipping is a cache hit, not a 50-110 ms load mid-fight.
func _check_models_warmed() -> void:
	var cached: Dictionary = AwModelCache._scenes
	var cold: Array[String] = []
	for art: Variant in AwWeaponArtTable.table().values():
		if art is AwWeaponVisual and (art as AwWeaponVisual).has_model() and not cached.has((art as AwWeaponVisual).model_path):
			cold.append((art as AwWeaponVisual).model_path)
	_check(cold.is_empty(), "every weapon model is cached before the first equip", "not cached: %s" % [cold])


func _weapon(me: Node, id: StringName) -> void:
	_entered += 1
	print("")
	print(id)
	var def: GSWeaponDef = AwWeaponCatalogue.table()[id]
	var _given = me.arsenal.give(id)
	me.arsenal.equip(me.arsenal.catalogue.get_def(id).slot)  # the game's slot (the railgun is pinned to primary)
	var held := await _until(func() -> bool: return me.arsenal.current() != null and me.arsenal.current().def.id == id and _holding(), 3.0)
	if not _check(held, "%s is in the hands" % id):
		_finished += 1
		return
	await _seconds(1.0)
	_check_hold_depth(id)
	var sampler: GSFpsSampler = _client.get("_sampler")
	var yaw: float = sampler.yaw
	var hip_x := 0.0
	var first_size := {}
	for phase: String in PHASES:
		var worst := {"reach": 0.0, "pixel": 0.0, "near": INF, "sets": 1, "n": 0, "wall": 0.0, "sprint": 0.0, "hand": "-", "behind": 0, "need": 0.0, "arm": 0.0, "armlen": 0.0, "ext": 0.0, "scale": 1.0, "skel": 1.0, "seen": "-", "bob_lo": null, "bob_hi": null}
		match phase:
			"hip":
				await _sample(worst, 0.4)
				hip_x = _holder_x()
				first_size = ViewarmsSize.drawn(_client)
				_check_arms_layer(me, id)
				var hip_seen := ViewarmsScreen.hands(_client)
				print("  note  %s hip: hands on the 16:9 frame%s" % [id, hip_seen.line])
				if StringName(id) in HIP_CLEAR_OF_HUD:
					# Only hands drawn on the frame: the knife parks its empty hand far off it (x -4, y 10).
					var drawn_most := Vector2(-INF, -INF)
					for box: Rect2 in (hip_seen.boxes as Dictionary).values():
						if box.intersects(Rect2(0.0, 0.0, 1.0, 1.0)):
							drawn_most = drawn_most.max(box.end)
					var slack := float(HIP_HUD_SLACK.get(StringName(id), 0.0))
					_check(drawn_most.x <= ViewarmsScreen.HUD_COLUMN_X + slack and drawn_most.y <= ViewarmsScreen.SCREEN_BOTTOM_Y,
						"%s hip: the drawn hands are clear of the HUD column (+%.2f) and the bottom edge" % [id, slack], hip_seen.line)
				if id in SIDEARMS:
					_check_support_height(id)
					_check_hands_on_screen(id)
				# The firing hand closes round the grip on a sidearm and on the long guns too (a flat "paddle", FC judge 2026-12-16).
				# The machine pistol, battle, burst and marksman rifles and the minigun too: their firing hands sat beside or
				# below the grip in footage-1217 (seg3 #28, #34, seg1 #10, seg3 #10).
				if id == &"knife":
					_check_knife_grip()
					await _check_knife_swing()
				if id in SIDEARMS or id in WRAPPED_LONG:
					_check_firing_wrap(id)
					_check_mesh_contact(id)
					_check_handle_loop(id)
				if String(AwWeaponArt.row_of(id).get("tier", "")) in ["primary", "heavy"]:
					_check_support_contact(id)
				if float(AwWeaponArt.row_of(id).get("bolt_lift", 0.0)) != 0.0:
					await _check_bolt_hand(me, id)
				if id in LAUNCHERS:
					_check_gun_on_screen(id)
				if id in SCREEN_RELOADS:
					_check_hands_on_screen(id)
				if id in FRONT_GRIP_SIDEARMS:
					var kind: StringName = ((_client.get("view_arms") as Node3D).get(&"arms") as GSPlayerViewArms).get(&"_grip").kind
					_check(kind == FcViewArms.FOREGRIP_SIDEARM, "%s hip: the support hand holds the front grip in the fore grip's pose (%s, want %s)" % [id, kind, FcViewArms.FOREGRIP_SIDEARM])
			"aim":
				# A reload lowers the aim by design (AwViewModel._advance_aim): a tube still loading from the draw
				# held the shotgun at fraction 0.46 on some runs. Aim from a gun that is idle, and say when it was not.
				var busy: bool = me.arsenal.is_reloading() or me.arsenal.is_switching()
				if busy:
					print("  note  %s aim: waiting for a %s (magazine %d)" % [id, "reload" if me.arsenal.is_reloading() else "draw", me.arsenal.current().magazine])
				_check(await _until(func() -> bool: return not me.arsenal.is_reloading() and not me.arsenal.is_switching(), 6.0), "%s aim: the gun is idle before the sights go up" % id)
				Input.action_press(&"arena_aim")
				await _sample(worst, 0.8)
				_check_centred(id, hip_x)
				Input.action_release(&"arena_aim")
				await _seconds(0.5)
			"look down", "look up":
				sampler.look_at_angles(yaw, -70.0 if phase == "look down" else 70.0)
				# The pitch snaps 70 degrees in one frame and the arms follow it over a few: sampling from the snap measured
				# the catch-up (incendiary look down 0.58-0.95 m on some runs, 0 on others). Measure the held pose once still.
				var still := await _hands_still(1.5)
				_check(still, "%s %s: the hands come to rest after the look" % [id, phase])
				await _sample(worst, 0.6)
				sampler.look_at_angles(yaw, 0.0)
				await _seconds(0.4)
			"run into the wall":
				Input.action_press(&"gs_fps_forward")
				Input.action_press(&"gs_fps_sprint")
				await _sample(worst, 3.0)
				_check(worst.sprint >= 0.99, "%s sprint: the gun goes to its sprint carry with no weapon key down" % id, "sprint blend %.2f over %d samples" % [worst.sprint, worst.n])
				# The 1217 judge saw the knife frozen in one place over 7 s of sprinting: the stride moves what is held.
				var swing := 0.0 if worst.bob_lo == null else ((worst.bob_hi as Vector3) - (worst.bob_lo as Vector3)).length()
				_check(swing >= SPRINT_SWING_M, "%s sprint: the held weapon swings with the stride (%.3f m, at least %.3f)" % [id, swing, SPRINT_SWING_M])
				Input.action_release(&"gs_fps_forward")
				Input.action_release(&"gs_fps_sprint")
				sampler.look_at_angles(yaw + 180.0, 0.0)
				yaw += 180.0
				await _seconds(0.5)
			"reload":
				if not await _reload(me, id, def, worst, first_size):
					continue
		var what := "%s %s: hands %.3f m from their grips, %.1f px off the drawn grip, longest arm %.3f m, %d samples" % [id, phase, worst.reach, worst.pixel, worst.armlen, worst.n]
		var detail := "worst %s (%.2f m from its shoulder, arm %.2f m, shoulder out %.3f, figure scale %.3f, skeleton %.3f), %d hand targets behind the eye, nearest hand %.3f m, arm sets %d, wall %.2f, sprint %.2f; %s" % [worst.hand, worst.need, worst.arm, worst.ext, worst.scale, worst.skel, worst.behind, worst.near, worst.sets, worst.wall, worst.sprint, worst.seen]
		_check(worst.reach <= REACH_M and worst.pixel <= PIXEL_PX and worst.sets == 1 and worst.near > _near() and worst.armlen <= ARM_CHAIN_MAX_M and worst.scale <= SKELETON_SCALE_MAX, what, detail)
	_finished += 1


## Empties the named gun and holds reload until it begins, then samples every reload frame and gates the drawn size;
## false when the phase does not apply or the reload never began (no phase line then).
func _reload(me: Node, id: StringName, def: GSWeaponDef, worst: Dictionary, first_size: Dictionary) -> bool:
	if not def.uses_magazine():
		return false
	# The reload is the named gun's: in `--only launcher,quad_launcher` an earlier phase left a rifle in the quad's
	# slot 3 (2026-12-15, likely a floor pickup), so this phase emptied and reloaded the rifle and blamed the quad.
	if me.arsenal.current() == null or me.arsenal.current().def.id != id:
		print("  note  %s reload: %s was in the hands; giving %s again" % [id, me.arsenal.current().def.id if me.arsenal.current() != null else &"nothing", id])
		var _again = me.arsenal.give(id)
		me.arsenal.equip(me.arsenal.catalogue.get_def(id).slot)
		if not _check(await _until(func() -> bool: return me.arsenal.current() != null and me.arsenal.current().def.id == id and _holding() and not me.arsenal.is_switching(), 3.0), "%s is in the hands for its reload" % id):
			return false
	me.arsenal.current().magazine = 1 if def.magazine > 1 else 0
	# Hold the key until the arsenal takes it. The press is read on the next simulated tick and a reload is
	# refused while a sprint, a draw or the previous phase's state is still settling, so a fixed wall-clock hold
	# (0.2 s) released the key before a loaded machine had ticked once.
	var began_ms := Time.get_ticks_msec()
	Input.action_press(&"arena_reload")
	var began := await _until(func() -> bool: return me.arsenal.is_reloading(), RELOAD_BEGIN_S)
	Input.action_release(&"arena_reload")
	if not _check(began, "%s reloads" % id, "key held %d ms, switching %s, magazine %d" % [Time.get_ticks_msec() - began_ms, me.arsenal.is_switching(), me.arsenal.current().magazine]):
		return false
	var grew := {"drift": 0.0, "key": "", "mesh": "-", "n": 0}
	var seen := {"n": 0, "out": 0, "off": -INF, "line": "-"}
	var turned := {"rest": INF, "most": 0.0, "phase": "-"}
	var mag := {"n": 0, "far": 0.0, "phase": "-"}
	while me.arsenal.is_reloading():
		await _sample(worst, 0.0)
		_size_drift(first_size, grew, me, id)
		_reload_turn(me, id, turned)
		_reload_mag_in_hand(me, id, mag)
		if id in SCREEN_RELOADS and _holding():
			ViewarmsScreen.worst(_client, seen)
	if id in SCREEN_RELOADS:
		_check(seen.n > 0 and seen.out == 0, "%s reload: both hands stay on screen on every frame (%d of %d frames off it, worst %+.2f past the edge)" % [id, seen.out, seen.n, seen.off], "%s; off by phase %s" % [seen.line, seen.get("phases", {})])
	# footage-1217 seg1 #11, seg2 #17: the quad launcher's rear-tube reload swung it about the grip until the screen showed
	# the back of its tubes, a gun turned sideways; seg3 #39: the battle rifle tilted 45 degrees.
	_check(turned.most <= RELOAD_TURN_DEG, "%s reload: the muzzle swings at most %.0f degrees sideways off its hip line (turned %.0f, in %s)" % [id, RELOAD_TURN_DEG, turned.most, turned.phase])
	# footage-1217 seg1 #13: the burst rifle's magazine read as detached and low through its reload.
	if mag.n > 0:
		_check(mag.far <= MAG_HAND_M, "%s reload: a magazine out of its well is in the support hand on every carried frame (%.3f m at worst, at most %.2f, in %s; %d frames)" % [id, mag.far, MAG_HAND_M, mag.phase, mag.n])
	_check(grew.n > 0 and absf(grew.drift) <= ViewarmsSize.max_drift(), "%s reload: the drawn view model keeps its hip size (%s %+.0f%%, largest mesh %s, %d frames)" % [id, grew.key, grew.drift * 100.0, grew.mesh, grew.n])
	return true


## How far a reload may swing the muzzle off its hip line, seen from the eye (yaw and pitch together).
const RELOAD_TURN_DEG := 30.0


## Keeps in [param turned] the largest sideways angle (about the eye's up) between the gun's forward this frame and its first
## reload frame's, and the reload phase it happened in.
## How far the gun's own magazine (its middle) may sit from the drawn support palm while the hand carries it (metres).
const MAG_HAND_M := 0.08
## The reload phases in which the hand carries the gun's own magazine; `pouch` only when it was not dropped.
const MAG_CARRIED: Array[String] = ["mag_out", "rise", "mag_in"]


## Keeps in [param mag] the farthest the gun's own magazine, out of its well, sat from the drawn support palm.
func _reload_mag_in_hand(me: Node, id: StringName, mag: Dictionary) -> void:
	if not _holding() or me.arsenal.current() == null or me.arsenal.current().def.id != id:
		return
	var model: AwViewModel = me.weapons.view_model()
	var props: Variant = model.get(&"_props") if model != null else null
	var seq: Variant = model.get(&"_seq") if model != null else null
	if not (props is Object) or not (seq is Object):
		return
	var own: Variant = (props as Object).get(&"_own")
	if not (own is Node3D) or not is_instance_valid(own) or not (own as Node3D).is_visible_in_tree():
		return
	var phase := str((seq as Object).call(&"phase_at", float(model.get(&"_reload_fraction"))))
	if not (phase in MAG_CARRIED or (phase == "pouch" and not bool((seq as Object).get(&"dropped")))):
		return
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	if held == null or held.hands().size() < 2:
		return
	var cam: Camera3D = _client.get("player").camera
	var c := cam.global_transform
	var palm := held.hands()[1].global_transform * Vector3(0.0, 0.05, 0.0)
	var k: float = arms.get(&"_depth")
	palm = c * ((c.affine_inverse() * palm) * k)
	var node := own as Node3D
	var middle := node.global_transform * ((props as Object).get(&"_own_centre") as Vector3)
	var d := _screen_gap(c, palm, middle, k)
	mag.n += 1
	if d > float(mag.far):
		mag.far = d
		mag.phase = phase


func _reload_turn(me: Node, id: StringName, turned: Dictionary) -> void:
	if not _holding() or me.arsenal.current() == null or me.arsenal.current().def.id != id:
		return
	var model: AwViewModel = me.weapons.view_model()
	var gun: Node3D = model.get(&"_weapon") if model != null else null
	if gun == null:
		return
	var art: Variant = model.get(&"_art")
	var forward: Vector3 = (art as Object).get(&"model_forward") if art is Object else Vector3.FORWARD
	var cam: Camera3D = _client.get("player").camera
	var along := (cam.global_basis.inverse() * (gun.global_basis * forward)).normalized()
	if turned.rest is float:
		turned.rest = along
		return
	# Sideways only: a magazine gun lifts its muzzle on purpose, a gun swung across the view shows its back.
	var flat := Vector3(along.x, 0.0, along.z)
	var rest_flat := Vector3((turned.rest as Vector3).x, 0.0, (turned.rest as Vector3).z)
	if flat.length() < 0.2 or rest_flat.length() < 0.2:
		return
	var deg := rad_to_deg(flat.angle_to(rest_flat))
	if deg > float(turned.most):
		turned.most = deg
		var seq: Variant = model.get(&"_seq")
		turned.phase = str((seq as Object).call(&"phase_at", float(model.get(&"_reload_fraction")))) if seq is Object else "-"


## How far apart on screen a drawn hand point [param seen] (already pushed out to the gun's depth) and a point on the gun
## [param at] are, in life-size metres at the gun point: the angle between their eye rays times its distance. Depth is left out
## on purpose: GSPlayerViewArms keeps a wrist [member FcViewArms.hand_min_depth] off the eye, so a hand on a knob or magazine
## nearer than that is drawn further along the same ray, the same pixels a little larger.
static func _screen_gap(c: Transform3D, seen: Vector3, at: Vector3, k: float) -> float:
	var p := c.affine_inverse() * seen
	var t := c.affine_inverse() * at
	return p.normalized().angle_to(t.normalized()) * t.length() / k


## How near the drawn firing palm stays to a turn-bolt's knob while the hand is on it, and how far the gun may swing off its
## hip line through the cycle. footage-1217 seg1 #10, #12, seg3 #29: on the marksman the right hand stayed a fist beside the
## grip, the bolt floated off the rifle and the rifle swung near-vertical between shots.
const BOLT_HAND_M := 0.08
const BOLT_SWING_DEG := 30.0

## Fires one shot from the hip and follows the cycle frame by frame: the firing hand (seen where the eye sees it, as
## [method _check_mesh_contact] does) must reach the handle's knob while [method AwViewModel.bolt_grip_amount] says it is
## on it, and the muzzle must stay within [constant BOLT_SWING_DEG] of where it pointed before the shot.
func _check_bolt_hand(me: Node, id: StringName) -> void:
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var vm: AwViewModel = _client.get("view_model")
	var art: AwWeaponVisual = vm.get(&"_art")
	var holder: Node3D = vm.get(&"_holder")
	var cam: Camera3D = _client.get("player").camera
	var k: float = arms.get(&"_depth")
	var along := func() -> Vector3:
		var gun: Node3D = vm.get(&"_weapon")
		return (cam.global_basis.inverse() * (gun.global_basis * art.model_forward)).normalized()
	var rest: Vector3 = along.call()
	me.arsenal.current().magazine = maxi(me.arsenal.current().magazine, 3)
	Input.action_press(&"arena_fire")
	await get_tree().process_frame
	Input.action_release(&"arena_fire")
	var on := 0
	var far := 0.0
	var worst := ""
	var swing := 0.0
	var end := Time.get_ticks_msec() + int((art.cycle_time + 0.6) * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		swing = maxf(swing, rad_to_deg((along.call() as Vector3).angle_to(rest)))
		if vm.bolt_grip_amount() < 0.9 or held.hands().is_empty():
			continue
		var c := cam.global_transform
		var palm := held.hands()[0].global_transform * Vector3(0.0, 0.05, 0.0)
		palm = c * ((c.affine_inverse() * palm) * k)
		var shift: Vector3 = vm.get(&"_cycle_shift")
		var knob := holder.get_parent_node_3d().global_transform * (holder.transform * art.cycle_at + shift)
		var gap := _screen_gap(c, palm, knob, k)
		if gap > far:
			far = gap
			worst = "palm %s knob %s in the eye's space" % [c.affine_inverse() * palm, c.affine_inverse() * knob]
		on += 1
	_check(on > 0 and far <= BOLT_HAND_M, "%s bolt: the firing hand is on the handle's knob while it works it (%.3f m at worst, at most %.2f; %d frames on it)" % [id, far, BOLT_HAND_M, on], "depth x%.2f, %s" % [k, worst])
	_check(swing <= BOLT_SWING_DEG, "%s bolt: the gun swings at most %.0f degrees off its hip line through the cycle (%.0f)" % [id, BOLT_SWING_DEG, swing])
	await _seconds(0.3)


## Near a wall AwViewOverlay draws only the view model's layer over the world: arms on any other layer stay behind
## the wall while the gun is drawn over it (the hands vanished for seconds in the atrium real-match frames).
func _check_arms_layer(me: Node, id: StringName) -> void:
	var model: AwViewModel = me.weapons.view_model()
	var arms: Node = (_client.get("view_arms") as Node3D).get(&"arms")
	var mask := 1 << (model.view_layer - 1)
	var off: Array[String] = []
	var meshes := arms.find_children("*", "VisualInstance3D", true, false)
	for vi: Node in meshes:
		if (vi as VisualInstance3D).layers & mask == 0:
			off.append("%s (layers %d)" % [vi.name, (vi as VisualInstance3D).layers])
	_check(not meshes.is_empty() and off.is_empty(), "%s hip: the arms' %d meshes are on the view model's layer %d, which the wall overlay draws" % [id, meshes.size(), model.view_layer], "off it: %s" % [off])


## Keeps in [param grew] the largest relative change of the drawn size from [param first] (ViewarmsSize).
func _size_drift(first: Dictionary, grew: Dictionary, me: Node, id: StringName) -> void:
	# Only the weapon being reloaded: in `--only launcher,quad_launcher` the arsenal handed over a rifle (2.6x the quad's
	# mesh scale) while is_reloading() still read true, and the check blamed the quad for the rifle.
	if not first.is_empty() and _holding() and me.arsenal.current() != null and me.arsenal.current().def.id == id:
		ViewarmsSize.drift(first, ViewarmsSize.drawn(_client), grew)


## `-- --only a,b` plays only those weapon ids (a quick rerun of one family).
func _only() -> PackedStringArray:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--only")
	return args[at + 1].split(",") if at >= 0 and at + 1 < args.size() else PackedStringArray()


## A sidearm's support hand wraps the firing hand, not above it ([constant SIDEARMS]).
func _check_support_height(id: StringName) -> void:
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var skeleton := (held.arms() as GSHumanoidFigure).skeleton()
	var to_eye: Transform3D = (_client.get("player").camera as Camera3D).global_transform.affine_inverse()
	var y := func(bone: String) -> float: return (to_eye * (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(bone)).origin)).y
	var firing: float = y.call("Middle1.R")
	var support: float = y.call("Middle1.L")
	_check(support <= firing + SUPPORT_RISE_M, "%s hip: the support hand sits no higher than the firing hand (%.3f m above it, at most %.2f)" % [id, support - firing, SUPPORT_RISE_M])


## A sidearm's firing hand wraps its handle: the palm on the handle's right side, the middle and ring tips closed round
## to its left, within WRAP_TIP_M of the handle's line, and the fingers along the barrel, not across it. Reach and pixel
## only hold the wrist on its target; the revolver's gloves met theirs lying flat under the cylinder (FC judge round 11, D1).
func _check_firing_wrap(id: StringName) -> void:
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var grip: GSViewGrip = arms.get(&"_grip")
	var vm: AwViewModel = _client.get("view_model")
	var hands := held.hands()
	if not _check(hands.size() == 2 and hands[0].visible, "%s hip: the real firing hand is drawn" % id):
		return
	var hand: GSViewHand = hands[0]
	var weapon: Node3D = vm.get(&"_weapon")
	var b := weapon.global_transform.basis.orthonormalized()
	var at := grip.grip_world()
	var barrel := (vm.muzzle_transform().origin - at)
	barrel = (barrel - b.y * barrel.dot(b.y)).normalized()
	var fingers := hand.global_transform.basis.y.normalized()
	var palm := hand.global_transform.basis.z.normalized()
	var off := 0.0
	var left := INF
	for finger: StringName in [&"middle", &"ring"]:
		var d := hand.global_transform * hand.tip(finger) - at
		off = maxf(off, (d - b.y * d.dot(b.y)).length())
		left = minf(left, -d.dot(b.x))
	var along := fingers.dot(barrel)
	var palm_in := -palm.dot(b.x)
	# The arms' nearest-wrist rule (hand_min_depth) moves a wrist out along the view when its grip is nearer the eye, and
	# the hand then slides off the handle toward the muzzle: the grip itself must sit at least that deep.
	var depth := -(held.global_transform.affine_inverse() * at).z
	var min_depth: float = held.get(&"hand_min_depth")
	_check(depth >= min_depth, "%s hip: the firing grip sits %.3f m out, at least the arms' nearest wrist %.2f, so the hand stays on it" % [id, depth, min_depth])
	var wrist: bool = FcViewArms.hand_kinds.get(id, &"") == &"sniper"
	var want_along := WRAP_ALONG_WRIST if wrist else WRAP_ALONG
	var want_left := WRAP_LEFT_WRIST_M if wrist else 0.0
	_check(off <= WRAP_TIP_M and left >= want_left and along >= want_along and palm_in >= WRAP_PALM,
		"%s hip: the firing fingers close round the %s (tips %.3f m off its line, at most %.3f; %.3f m to its left, at least %.2f)" % [id, "stock wrist" if wrist else "handle", off, WRAP_TIP_M, left, want_left],
		"fingers along the barrel %.2f (at least %.2f), palm toward the gun %.2f (at least %.2f)" % [along, want_along, palm_in, WRAP_PALM])


## A sidearm's firing hand touches the drawn gun: the middle and ring tips and the palm's centre each within CONTACT_M of
## the weapon's mesh (closest point on its triangles, world), so a socket off the handle cannot pass.
func _check_mesh_contact(id: StringName) -> void:
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var vm: AwViewModel = _client.get("view_model")
	var hand: GSViewHand = held.hands()[0]
	var weapon: Node3D = vm.get(&"_weapon")
	var tris := _weapon_tris(weapon)
	var grip: GSViewGrip = arms.get(&"_grip")
	var b := weapon.global_transform.basis.orthonormalized()
	# The arms are drawn [member FcViewArms._depth] times further off about the eye than they stand (same pixels), so each
	# hand point is pushed out by it to where the eye sees it, and its distance to the mesh brought back to life size.
	var k: float = arms.get(&"_depth")
	var cam := (_client.get("player").camera as Camera3D).global_transform
	var seen := func(p: Vector3) -> Vector3: return cam * ((cam.affine_inverse() * p) * k)
	var points := {&"socket": grip.grip_world(), &"palm": hand.global_transform * Vector3(0.0, 0.05, 0.0),
		&"middle": hand.global_transform * hand.tip(&"middle"), &"ring": hand.global_transform * hand.tip(&"ring"),
		&"index": hand.global_transform * hand.tip(&"index")}
	var worst := 0.0
	var line := "depth x%.2f" % k
	for key: StringName in points:
		var p: Vector3 = seen.call(points[key])
		var d := (_closest_on(tris, p) - p) / k
		line += " %s %.3f (%.3f,%.3f,%.3f)" % [key, d.length(), d.dot(b.x), d.dot(b.y), d.dot(b.z)]
		# The index is shown, not judged: it hooks the trigger inside the guard, and no art row marks the trigger yet.
		if key != &"socket" and key != &"index":
			worst = maxf(worst, d.length())
	# The tracer and the flash leave from muzzle_transform: it must be on the drawn barrel's front, not beside or under it
	# (revolver round 4 D2: the first-person tracer started at the screen's bottom edge, below and left of the gun).
	var muzzle := vm.muzzle_transform().origin
	var ahead := -cam.basis.z.normalized()
	var front := -INF
	for v in tris:
		front = maxf(front, (v - cam.origin).dot(ahead))
	var off_mesh := _closest_on(tris, muzzle).distance_to(muzzle)
	var short := front - (muzzle - cam.origin).dot(ahead)
	var off_most := MUZZLE_ROTARY_M if id in ROTARY else MUZZLE_M
	_check(off_mesh <= off_most and short <= MUZZLE_M, "%s hip: the muzzle point is on the drawn barrel's front (%.3f m off the mesh, at most %.2f; %.3f m behind its front, at most %.2f)" % [id, off_mesh, off_most, short, MUZZLE_M])
	_check(worst <= CONTACT_M, "%s hip: the firing hand touches the gun's mesh (worst %.3f m, at most %.2f)" % [id, worst, CONTACT_M], line)


## The knife is in the fist, not beside it: palm and the middle and ring tips within KNIFE_GRIP_M of the knife's own mesh.
## Degrees a swing's keys [param keys] ([t, offset, rot]) are turned at fraction [param t], linear between keys.
static func _key_turn(keys: Array, t: float) -> float:
	for i in range(1, keys.size()):
		var b: Array = keys[i]
		if t <= float(b[0]):
			var a: Array = keys[i - 1]
			var f := inverse_lerp(float(a[0]), float(b[0]), t)
			return (a[2] as Vector3).lerp(b[2] as Vector3, f).length()
	return 0.0


func _check_knife_grip() -> void:
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var weapon: Node3D = (_client.get("view_model") as AwViewModel).get(&"_weapon")
	var tris := _weapon_tris(weapon) if weapon != null else PackedVector3Array()
	if not _check(not tris.is_empty(), "knife hip: the knife is drawn with a mesh"):
		return
	# The real-match capture films a semi gun's press 0.04 s on, a swing after the melee wait: on the gun's wait the knife
	# never showed a slash in 30 frames (1218 judge D4).
	var catalogue: Object = _client.get("player").arsenal.catalogue
	var knife_early := ClipRules.one_per_press(catalogue.get_def(&"knife"))
	var pistol_early := ClipRules.one_per_press(catalogue.get_def(&"pistol"))
	_check(not knife_early and pistol_early, "knife hip: the capture films the knife's swing on the melee wait, a pistol's press on the gun's (knife early %s, pistol early %s)" % [knife_early, pistol_early])
	# And the melee wait lands in the swing, not before it: at 0.12 s the blade had barely left the hold and 30 frames
	# showed no slash on any camera (1218 judge D1). Both the view swing and the person's (world model) are well turned.
	var wait := ClipRules.swing_peak_wait()
	var world_turn := _key_turn(AwWorldModel.SWING_KEYS, wait / AwWorldModel.SWING_SECONDS)
	var tun := AwWeaponPoseTunables.new()
	var view_turn := _key_turn(tun.swing_keys, wait / tun.swing_seconds)
	_check(wait >= 0.15 and wait <= 0.3 and view_turn >= 30.0 and world_turn >= 30.0, "knife hip: the capture films the swing at its peak (wait %.3f s, view turned %.0f deg, person's arm %.0f deg; 0.15-0.3 s, both at least 30)" % [wait, view_turn, world_turn])
	var hand: GSViewHand = held.hands()[0]
	var k: float = arms.get(&"_depth")
	var cam := (_client.get("player").camera as Camera3D).global_transform
	var worst := 0.0
	var line := "depth x%.2f" % k
	for key: StringName in [&"palm", &"middle", &"ring"]:
		var local := Vector3(0.0, 0.05, 0.0) if key == &"palm" else hand.tip(key)
		var p := cam * ((cam.affine_inverse() * (hand.global_transform * local)) * k)
		var d := _closest_on(tris, p).distance_to(p) / k
		line += " %s %.3f" % [key, d]
		worst = maxf(worst, d)
	_check(worst <= KNIFE_GRIP_M, "knife hip: the fist closes on the knife's handle (worst %.3f m off its mesh, at most %.3f)" % [worst, KNIFE_GRIP_M], line)
	# Up against the guard, not at the pommel: the 1217 judge saw the ribbed grip bare between the guard and the
	# fingers. The index finger's place along the handle, from the guard, in the model's own metres.
	var index_w := cam * ((cam.affine_inverse() * (hand.global_transform * hand.tip(&"index"))) * k)
	var t := (weapon.global_transform.affine_inverse() * index_w - KNIFE_POMMEL).dot(KNIFE_AXIS)
	_check(KNIFE_GUARD_T - t <= KNIFE_GUARD_GAP_M, "knife hip: the index finger rides up against the guard (%.3f m below it along the handle, at most %.3f)" % [KNIFE_GUARD_T - t, KNIFE_GUARD_GAP_M], "index t %.3f of guard %.3f" % [t, KNIFE_GUARD_T])
	# Nor the pommel half bare below the little finger (1217 real match: the ribbed handle ran on past the fist "through the wrist").
	var pinky_w := cam * ((cam.affine_inverse() * (hand.global_transform * hand.tip(&"pinky"))) * k)
	var tp := (weapon.global_transform.affine_inverse() * pinky_w - KNIFE_POMMEL).dot(KNIFE_AXIS)
	_check(tp - KNIFE_GRIP_FROM_T <= KNIFE_POMMEL_BARE_M, "knife hip: the little finger closes near the handle's end (%.3f m of bare handle below it, at most %.3f)" % [tp - KNIFE_GRIP_FROM_T, KNIFE_POMMEL_BARE_M], "pinky t %.3f, index t %.3f, handle %.3f-%.3f" % [tp, t, KNIFE_GRIP_FROM_T, KNIFE_GUARD_T])
	# Across the palm, out of the little-finger side: the 1217 real match drew the pommel running on down the forearm
	# (the handle in line with the sleeve, "through the wrist"). The hand's -Y is the forearm (GSViewHand's frame).
	var to_pommel := -(weapon.global_transform.basis * KNIFE_AXIS).normalized()
	var forearm := -hand.global_transform.basis.y.normalized()
	# The drawn forearm where the skeleton has one: wrist to elbow, as bent, not the hand's own frame.
	var skels := held.find_children("*", "Skeleton3D", true, false)
	if not skels.is_empty():
		var skel := skels[0] as Skeleton3D
		var lower := skel.find_bone("LowerArm.R")
		if lower >= 0:
			var elbow_w := skel.global_transform * skel.get_bone_global_pose(lower).origin
			forearm = (elbow_w - hand.global_position).normalized()
	var off_arm := rad_to_deg(to_pommel.angle_to(forearm))
	var cam3d := _client.get("player").camera as Camera3D
	var grip_px := cam3d.unproject_position(index_w)
	var pommel_px := cam3d.unproject_position(cam * ((cam.affine_inverse() * (weapon.global_transform * KNIFE_POMMEL)) * k))
	var wrist_px := cam3d.unproject_position(cam * ((cam.affine_inverse() * hand.global_position) * k))
	var elbow_px := cam3d.unproject_position(cam * ((cam.affine_inverse() * (hand.global_position + forearm * 0.25)) * k))
	var on_screen := rad_to_deg((pommel_px - grip_px).angle_to(elbow_px - wrist_px))
	_check(off_arm >= KNIFE_OFF_ARM_DEG and absf(on_screen) >= KNIFE_OFF_ARM_FRAME_DEG, "knife hip: the handle crosses the palm, not down the forearm (%.0f deg off it, %.0f on the frame, at least %.0f and %.0f)" % [off_arm, absf(on_screen), KNIFE_OFF_ARM_DEG, KNIFE_OFF_ARM_FRAME_DEG],
		"pommel %s forearm %s on the frame; handle %s, forearm %s in the camera" % [(pommel_px - grip_px).normalized(), (elbow_px - wrist_px).normalized(), cam.basis.inverse() * -to_pommel, cam.basis.inverse() * forearm])
	var cam_inv := cam.affine_inverse()
	var half := tan(deg_to_rad(cam3d.fov) * 0.5)
	var under := 0
	var top := Vector2(INF, INF)
	for v in tris:
		var c := cam_inv * v
		if c.z > -0.001:
			continue
		var s := _frame_of(c, half)
		if s.y < top.y:
			top = s
		if ABILITY_PROMPTS.has_point(s):
			under += 1
	_check(under == 0, "knife hip: the blade stays clear of the ability prompts (%d of %d corners under them)" % [under, tris.size()], "tip at %s on the frame, prompts %s" % [top, ABILITY_PROMPTS])
	# Leaning toward the screen centre, not upright: the blade's tip left of the index finger on the frame.
	var lean := rad_to_deg(Vector2(0.0, -1.0).angle_to(top - _frame_of(cam_inv * index_w, half)))
	_check(lean <= -KNIFE_LEAN_DEG, "knife hip: the blade leans toward the screen centre (%.0f deg from upright, at least %.0f to the left)" % [lean, KNIFE_LEAN_DEG], "tip %s" % top)
	var seen := ViewarmsScreen.hands(_client)
	var fist: Rect2 = seen.boxes.get(hand.name, Rect2(Vector2(INF, INF), Vector2.ONE))
	var shown := clampf((1.0 - fist.position.y) / maxf(fist.size.y, 0.001), 0.0, 1.0)
	_check(shown >= KNIFE_FIST_SHOWN, "knife hip: the fist shows on the frame (%.2f of its height above the bottom edge, at least %.2f)" % [shown, KNIFE_FIST_SHOWN], seen.line)


## A press swings the knife across the frame: filmed at the capture's melee wait, the 1218 judge saw one pose in 30
## frames (D1). The blade's tip must have moved on the frame by the time the capture shoots it, and at most it swings.
func _check_knife_swing() -> void:
	var vm: AwViewModel = _client.get("view_model")
	var cam3d := _client.get("player").camera as Camera3D
	var half := tan(deg_to_rad(cam3d.fov) * 0.5)
	var tip := func() -> Vector2:
		var cam_inv := cam3d.global_transform.affine_inverse()
		var top := Vector2(INF, INF)
		for v in _weapon_tris(vm.get(&"_weapon")):
			var c := cam_inv * v
			if c.z < -0.001:
				var f := _frame_of(c, half)
				if f.y < top.y:
					top = f
		return top
	var rest: Vector2 = tip.call()
	var wait := ClipRules.swing_peak_wait()
	var me: Node = _client.get("player")
	var fired := [0]
	var on_used := func(o: GSWeaponOutcome) -> void: fired[0] += 1 if o != null and o.used else 0
	me.weapons.used.connect(on_used)
	Input.action_press(&"arena_fire")
	var gone := 0.0
	var at_wait := -1.0
	var most := 0.0
	var frames := 0
	while gone < 0.6 or frames < 10:
		await get_tree().process_frame
		if frames == 2:
			Input.action_release(&"arena_fire")
		frames += 1
		gone += get_process_delta_time()
		var moved: float = ((tip.call() as Vector2) - rest).length()
		most = maxf(most, moved)
		if at_wait < 0.0 and gone >= wait:
			at_wait = moved
	Input.action_release(&"arena_fire")
	me.weapons.used.disconnect(on_used)
	_check(fired[0] > 0 and at_wait >= KNIFE_SWING_FRAME, "knife swing: the blade's tip has moved %.2f of the frame by the capture's wait (%.3f s, at least %.2f; %.2f at most)" % [at_wait, wait, KNIFE_SWING_FRAME, most],
		"rest %s, %d uses, %d frames over %.2f s" % [rest, fired[0], frames, gone])
	await _seconds(0.4)


## A camera-local point on the 16:9 frame, 0 to 1 across and down ([param half]: the tangent of half the field of view).
static func _frame_of(c: Vector3, half: float) -> Vector2:
	return Vector2(0.5 + 0.5 * (c.x / -c.z) / (half * ViewarmsScreen.SCREEN_ASPECT), 0.5 - 0.5 * (c.y / -c.z) / half)


## The visible faces of the drawn weapon, world space.
static func _weapon_tris(weapon: Node3D) -> PackedVector3Array:
	var tris := PackedVector3Array()
	for mi: Node in weapon.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree():
			continue
		var xf := m.global_transform
		for v in m.mesh.get_faces():
			tris.append(xf * v)
	return tris


## A two-handed gun's support hand holds the drawn gun at the hip: its palm's centre within SUPPORT_CONTACT_M of the weapon's
## mesh, as seen from the eye at the arms' drawn depth. Reach and pixel compare the hand with its own target, so a target
## moved off the gun (in-view lift, flank shift) passed with the hand floating beside the handguard (footage 2026-12-17:
## quad launcher, rail rifle, shotgun, carbine, marksman). A palm up to SUPPORT_CUPPED_M off passes when the middle and
## index tips are within SUPPORT_TIP_M: fingers closed on a thin tube hold the palm a hand's thickness off (the shotgun).
func _check_support_contact(id: StringName) -> void:
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var vm: AwViewModel = _client.get("view_model")
	var hands := held.hands()
	if hands.size() < 2 or not hands[1].visible:
		print("  note  %s hip: no drawn support hand, contact not measured" % id)
		return
	var hand: GSViewHand = hands[1]
	var weapon: Node3D = vm.get(&"_weapon")
	var tris := _weapon_tris(weapon)
	if not _check(not tris.is_empty(), "%s hip: the drawn gun has faces to hold" % id):
		return
	var grip: GSViewGrip = arms.get(&"_grip")
	var b := weapon.global_transform.basis.orthonormalized()
	var k: float = arms.get(&"_depth")
	var cam := (_client.get("player").camera as Camera3D).global_transform
	var seen := func(p: Vector3) -> Vector3: return cam * ((cam.affine_inverse() * p) * k)
	var points := {&"target": grip.support_world(), &"palm": hand.global_transform * Vector3(0.0, 0.05, 0.0),
		&"middle": hand.global_transform * hand.tip(&"middle"), &"index": hand.global_transform * hand.tip(&"index")}
	var dist := {}
	var line := "depth x%.2f" % k
	for key: StringName in points:
		var p: Vector3 = seen.call(points[key])
		var d := (_closest_on(tris, p) - p) / k
		line += " %s %.3f (%.3f,%.3f,%.3f)" % [key, d.length(), d.dot(b.x), d.dot(b.y), d.dot(b.z)]
		dist[key] = d.length()
	var palm: float = dist[&"palm"]
	var cupped: bool = palm <= SUPPORT_CUPPED_M and float(dist[&"middle"]) <= SUPPORT_TIP_M and float(dist[&"index"]) <= SUPPORT_TIP_M
	_check(palm <= SUPPORT_CONTACT_M or cupped, "%s hip: the support hand holds the gun's mesh (palm %.3f m off it, at most %.2f, or %.2f with both fingertips on it)" % [id, palm, SUPPORT_CONTACT_M, SUPPORT_CUPPED_M], line)


## A sidearm's drawn handle runs THROUGH the firing hand's middle and ring finger loops, seen from the eye: each finger's
## loop (palm under its knuckle, knuckle, both joints, tip) at the arms' drawn depth is pierced by the handle's own axis,
## measured from the gun's mesh (slice centres traced down from the grip point), inside the loop. The wrap and contact checks
## passed with the loops closed 3.8 cm in front of the revolver's handle: the frame held the grip at the arms' wrist floor,
## so the arms pushed the wrist, and the whole hand, out along the gun by its setback (revolver round 7).
func _check_handle_loop(id: StringName) -> void:
	var arms: Node3D = _client.get("view_arms")
	var held: GSPlayerViewArms = arms.get(&"arms")
	var grip: GSViewGrip = arms.get(&"_grip")
	var vm: AwViewModel = _client.get("view_model")
	var hand: GSViewHand = held.hands()[0]
	var k: float = arms.get(&"_depth")
	var cam := (_client.get("player").camera as Camera3D).global_transform
	var to_cam := cam.affine_inverse()
	# The gun is drawn where it stands; the grip point is in the arms' space, k times nearer the eye.
	var axis := _handle_axis(vm.get(&"_weapon"), cam * ((to_cam * grip.grip_world()) * k), grip.up_world(), grip.forward_world())
	if not _check(axis.size() == 2, "%s hip: the drawn handle's axis is measured from the mesh" % id):
		return
	var skeleton: Skeleton3D = hand.get(&"_skeleton")
	var joints: Array = hand.get(&"_joints")
	var line := "handle down (%.2f,%.2f,%.2f) rake %.1f deg" % [axis[1].dot(grip.forward_world().cross(grip.up_world())), axis[1].dot(grip.up_world()),
		axis[1].dot(grip.forward_world()), rad_to_deg(atan2(-axis[1].dot(grip.forward_world()), -axis[1].dot(grip.up_world())))]
	# Where the palm's centre sits off the handle's axis, in the grip's frame (metres, the arms' drawn depth): the way to move
	# a socket that misses (minigun, footage-1217 seg3 #10).
	var palm := cam * ((to_cam * (hand.global_transform * Vector3(0.0, 0.05, 0.0))) * k) - axis[0]
	palm -= axis[1] * palm.dot(axis[1])
	line += " palm off axis right %+.3f fwd %+.3f" % [palm.dot(grip.forward_world().cross(grip.up_world())), palm.dot(grip.forward_world())]
	var inside := 0
	for f: int in [2, 3]:
		var chain: Array = joints[f]
		var local: Array[Vector3] = []
		for j in 3:
			local.append(skeleton.transform * skeleton.get_bone_global_pose(int(chain[j])).origin)
		local.append(hand.tip(GSViewHand.FINGERS[f]))
		local.push_front(local[0] - Vector3(0.0, 0.04, 0.0))
		var loop := PackedVector3Array()
		for p in local:
			loop.append(cam * ((to_cam * (hand.global_transform * p)) * k))
		var hit := _pierce(loop, axis[0], axis[1])
		line += " %s %s" % [GSViewHand.FINGERS[f], hit]
		if hit.begins_with("in"):
			inside += 1
	_check(inside == 2, "%s hip: the drawn handle's axis passes inside the firing hand's middle and ring loops (%d of 2)" % [id, inside], line)


## Both hands sit left of the HUD's right column and above the bottom edge (ViewarmsScreen).
func _check_hands_on_screen(id: StringName) -> void:
	var now := ViewarmsScreen.hands(_client)
	var most: Vector2 = now.most
	_check(ViewarmsScreen.on_screen(most), "%s hip: both hands are on screen left of the HUD column (x %.2f <= %.2f, y %.2f <= %.2f)" % [id, most.x, ViewarmsScreen.HUD_COLUMN_X, most.y, ViewarmsScreen.SCREEN_BOTTOM_Y], now.line)


## The drawn gun at the hip on a 16:9 view: the model's cached box ([method AwModelCache.bounds]) through the weapon node
## as drawn, clipped to the frame, against the box the hip hold planned ([method AwHipHold.sized] under the view model's
## own lens) and against the row's `hip_cover` budget.
func _check_gun_on_screen(id: StringName) -> void:
	var view := _client.get("view_model") as AwViewModel
	var weapon: Node3D = view.get(&"_weapon")
	var art: AwWeaponVisual = view.get(&"_art")
	var camera: Camera3D = _client.get("player").camera
	var to_cam := camera.global_transform.affine_inverse() * weapon.global_transform
	var box := AwModelCache.bounds(art.model_path)
	var lens := view.fit_lens()
	var plan_xf := art.view_transform()
	var drawn := Rect2()
	var plan := Rect2()
	for i in 8:
		var corner := box.get_endpoint(i)
		var d := Rect2(HipHold.screen_point(to_cam * corner, camera.fov, 0.0), Vector2.ZERO)
		var p := Rect2(HipHold.screen_point(plan_xf * corner, lens.x, lens.y), Vector2.ZERO)
		drawn = d if i == 0 else drawn.merge(d)
		plan = p if i == 0 else plan.merge(p)
	drawn = _clipped(drawn)
	plan = _clipped(plan)
	var most: Vector2 = view.ads_rules.hip_cover_for(art.id)
	var off := maxf(maxf(absf(drawn.position.x - plan.position.x), absf(drawn.position.y - plan.position.y)), maxf(absf(drawn.end.x - plan.end.x), absf(drawn.end.y - plan.end.y)))
	_check(off <= PLAN_SLACK, "%s hip: the gun is drawn where the hip hold planned it (box off by %.3f <= %.2f; drawn %s, planned %s)" % [id, off, PLAN_SLACK, drawn, plan])
	_check((most.x <= 0.0 or drawn.size.x <= most.x + 0.005) and (most.y <= 0.0 or drawn.size.y <= most.y + 0.005), "%s hip: the gun covers at most its hip_cover %.2f x %.2f of the frame (drawn %.2f x %.2f)" % [id, most.x, most.y, drawn.size.x, drawn.size.y])


## [param r] cut to the 0..1 frame.
static func _clipped(r: Rect2) -> Rect2:
	var lo := r.position.clamp(Vector2.ZERO, Vector2.ONE)
	return Rect2(lo, r.end.clamp(Vector2.ZERO, Vector2.ONE) - lo)


## The drawn handle's axis under [param at] (world): [a point on it, its direction toward the butt], from the slice
## centres of the gun's mesh traced down [param up] (each slice's box centre within HANDLE_R of the last, in the model's
## metres: a grip point in the handle's middle was 6 cm from either face of the revolver drawn 4.3 times its size, so a
## world 3 cm gate found nothing since the hand closes on the section's middle); empty when fewer than three slices cut it.
static func _handle_axis(weapon: Node3D, at: Vector3, up: Vector3, forward: Vector3) -> Array[Vector3]:
	var right := forward.cross(up).normalized()
	var to_model := weapon.global_basis.inverse()
	var step := HANDLE_STEP / (to_model * up).length()
	var verts := PackedVector3Array()
	for mi: Node in weapon.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree():
			continue
		var xf := m.global_transform
		for v in m.mesh.get_faces():
			verts.append(xf * v - at)
	var centre := Vector2.ZERO  # (right, forward) of the slice above
	var centres: Array[Vector3] = []
	for s in HANDLE_SLICES:
		var h := -float(s) * step
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		# The section: where the triangles' edges cross the slice plane (a low-poly handle has no vertex in most slices).
		for t in range(0, verts.size() - 2, 3):
			for e in 3:
				var p := verts[t + e]
				var q3 := verts[t + (e + 1) % 3]
				var hp := p.dot(up) - h
				var hq := q3.dot(up) - h
				if (hp > 0.0) == (hq > 0.0) or hp == hq:
					continue
				var c := p.lerp(q3, hp / (hp - hq))
				var q := Vector2(c.dot(right), c.dot(forward))
				if (to_model * (right * (q.x - centre.x) + forward * (q.y - centre.y))).length() > HANDLE_R:
					continue
				lo = lo.min(q)
				hi = hi.max(q)
		if lo.x > hi.x:
			break
		centre = (lo + hi) * 0.5
		centres.append(at + right * centre.x + up * h + forward * centre.y)
	if centres.size() < 3:
		return []
	var mean := Vector3.ZERO
	for c in centres:
		mean += c / centres.size()
	var dir := centres[centres.size() - 1] - centres[0]
	# The line through the centres (least squares): power iteration from the end-to-end guess.
	for _i in 8:
		var next := Vector3.ZERO
		for c in centres:
			next += (c - mean) * (c - mean).dot(dir)
		if next.length() < 1e-9:
			break
		dir = next.normalized()
	if dir.dot(up) > 0.0:
		dir = -dir
	return [mean, dir.normalized()]


## Where the line through [param a] along [param d] meets the plane of the closed polygon [param loop]: "in" or "out" of
## it, with the crossing's distance from the loop's centre and the line's angle to the loop's plane.
static func _pierce(loop: PackedVector3Array, a: Vector3, d: Vector3) -> String:
	var n := Vector3.ZERO
	var mid := Vector3.ZERO
	for i in loop.size():
		var p := loop[i]
		var q := loop[(i + 1) % loop.size()]
		n += Vector3((p.y - q.y) * (p.z + q.z), (p.z - q.z) * (p.x + q.x), (p.x - q.x) * (p.y + q.y))
		mid += p / loop.size()
	n = n.normalized()
	var facing := absf(d.dot(n))
	if facing < 0.05:
		return "out(edge-on)"
	var x := a + d * ((mid - a).dot(n) / d.dot(n))
	var e1 := (loop[1] - loop[0]).normalized()
	e1 = (e1 - n * e1.dot(n)).normalized()
	var e2 := n.cross(e1)
	var px := Vector2((x - mid).dot(e1), (x - mid).dot(e2))
	var crossings := 0
	for i in loop.size():
		var p := Vector2((loop[i] - mid).dot(e1), (loop[i] - mid).dot(e2))
		var q := Vector2((loop[(i + 1) % loop.size()] - mid).dot(e1), (loop[(i + 1) % loop.size()] - mid).dot(e2))
		if (p.y > px.y) != (q.y > px.y) and px.x < p.x + (px.y - p.y) / (q.y - p.y) * (q.x - p.x):
			crossings += 1
	return "%s(%.3f m from its centre, %.0f deg to its plane)" % ["in" if crossings % 2 == 1 else "out", px.length(), rad_to_deg(asin(clampf(facing, 0.0, 1.0)))]


## The nearest point to [param p] on the triangles [param tris] (three vertices each).
static func _closest_on(tris: PackedVector3Array, p: Vector3) -> Vector3:
	var best := Vector3.INF
	var best_d := INF
	for i in range(0, tris.size() - 2, 3):
		var q := _closest_on_triangle(p, tris[i], tris[i + 1], tris[i + 2])
		var d := q.distance_squared_to(p)
		if d < best_d:
			best_d = d
			best = q
	return best


## Ericson's closest point on triangle abc to p.
static func _closest_on_triangle(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return a
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return b
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		return a + ab * (d1 / (d1 - d3))
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return c
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		return a + ac * (d2 / (d2 - d6))
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
	var denom := 1.0 / (va + vb + vc)
	return a + ab * (vb * denom) + ac * (vc * denom)


## How far the gun sits right of the eye's centre line, metres.
func _holder_x() -> float:
	var vm: AwViewModel = _client.get("view_model")
	var camera: Camera3D = _client.get("player").camera
	return absf((camera.global_transform.affine_inverse() * (vm.get(&"_holder") as Node3D).global_position).x)


## The gun is drawn near and large: under viewmodel_fov a full depth comp pushed it 1.2 to 1.6 m out (fc-fp-gun-scale-1).
func _check_hold_depth(id: StringName) -> void:
	var vm: AwViewModel = _client.get("view_model")
	var camera: Camera3D = _client.get("player").camera
	var depth := -(camera.global_transform.affine_inverse() * (vm.get(&"_holder") as Node3D).global_position).z
	_check(depth <= HOLD_FAR_M and is_equal_approx(vm.hands_depth_comp, FcViewArms.hold_depth_comp),
		"%s is held near (%.2f m out, at most %.1f)" % [id, depth, HOLD_FAR_M],
		"depth comp %.2f, cvar %.2f" % [vm.hands_depth_comp, FcViewArms.hold_depth_comp])


## Held aim must bring a weapon that can aim fully up, and its gun nearer the centre than at the hip.
func _check_centred(id: StringName, hip_x: float) -> void:
	var vm: AwViewModel = _client.get("view_model")
	if not vm.can_aim():
		return
	var x := _holder_x()
	_check(vm.aim_fraction() >= 0.99 and (x < hip_x - 0.02 or x < 0.03), "%s aim: sights up and gun centred" % id, "fraction %.2f, gun %.3f m off centre, %.3f at the hip" % [vm.aim_fraction(), x, hip_x])


## Every frame for [param seconds] (at least one), each measured while the arms hold the weapon.
func _sample(worst: Dictionary, seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	var first := true
	while first or Time.get_ticks_msec() < until:
		first = false
		# A zero timer fires after the frame's _process, as drawn: at process_frame the player has stepped and the arms have not yet followed.
		await get_tree().process_frame
		await get_tree().create_timer(0.0).timeout
		var vm: AwViewModel = _client.get("view_model")
		var arms: Node3D = _client.get("view_arms")
		if vm == null or vm.is_scoped() or not _holding() or not arms.visible:
			continue
		var eye: Vector3 = _client.get("player").camera.global_position
		var jumped := eye.distance_to(_last_eye) > 1.0
		_last_eye = eye
		if jumped:
			continue
		worst.n += 1
		worst.wall = maxf(worst.wall, float(vm.get(&"_wall").get(&"amount")))
		worst.sprint = maxf(worst.sprint, float(vm.get(&"_sprint")))
		var animated: Node3D = vm.get(&"_animated")
		if float(vm.get(&"_sprint")) > 0.5:
			var at := animated.transform.origin
			worst.bob_lo = at if worst.bob_lo == null else (worst.bob_lo as Vector3).min(at)
			worst.bob_hi = at if worst.bob_hi == null else (worst.bob_hi as Vector3).max(at)
		var grip: GSViewGrip = arms.get(&"_grip")
		var held: GSPlayerViewArms = arms.get(&"arms")
		var skeleton := (held.arms() as GSHumanoidFigure).skeleton()
		var camera: Camera3D = _client.get("player").camera
		var pairs := [["Middle1.R", grip.grip_world(), grip.grip, held.palm_offset]]
		if grip.is_two_hand():
			var p: Vector3 = held.palm_offset
			pairs.append(["Middle1.L", grip.support_world(), grip.support, Vector3(-p.x, p.y, p.z)])
		# Real hands (gs-player-char 28) seat each wrist where its closed fingers land on the grip, not at palm_offset.
		var wrists: Array = held.call(&"wrist_targets", grip) if held.has_method(&"wrist_targets") else []
		for pair: Array in pairs:
			if -(camera.global_transform.affine_inverse() * (pair[1] as Vector3)).z < _near():
				worst.behind += 1
				continue
			var hand := skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(pair[0])).origin
			var target: Vector3 = pair[1] + held.global_transform.basis * (pair[3] as Vector3)
			var w := pairs.find(pair)
			if w < wrists.size() and (wrists[w] as Vector3).is_finite():
				target = wrists[w]
			# hand_min_depth keeps a wrist off the eye (0.28 m at the hip, 0.1 aimed), so a grip nearer than that (a sniper aimed) is reached to within the shortfall.
			var depth := -(camera.global_transform.affine_inverse() * target).z
			var off := maxf(hand.distance_to(target) - maxf(held.hand_min_depth - depth, 0.0), 0.0)
			if off > worst.reach:
				worst.reach = off
				worst.hand = pair[0]
				var side := (pair[0] as String).right(1)
				var at := func(bone: String) -> Vector3: return skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(bone + side)).origin
				var shoulder: Vector3 = at.call("UpperArm.")
				worst.need = shoulder.distance_to(target)
				worst.arm = shoulder.distance_to(at.call("LowerArm.")) + (at.call("LowerArm.") as Vector3).distance_to(hand)
				worst.ext = float(held.get(&"reach_extended_left" if side == "L" else &"reach_extended_right"))
				# The figure's scale, not the skeleton's: a registered team body's skeleton carries its own fit to the figure's
				# height (fc_swat's raw 1.2 m rig drew at 1.57), which is not the arms node growing.
				worst.scale = (held.arms() as Node3D).global_transform.basis.get_scale().x
				worst.skel = skeleton.global_transform.basis.get_scale().x
				# Where the hand and its target sat in the eye's frame, and the hold: an intermittent miss (incendiary look down 0.9 m) is read from the line alone.
				var eye_of: Transform3D = camera.global_transform.affine_inverse()
				var player: Node = _client.get("player")
				var cur: Variant = player.arsenal.current() if player != null and player.arsenal != null else null
				worst.seen = "pose %s, %s, hand %s, target %s in the eye's frame; drawn %s, in hand %s" % [arms.get(&"_pose"), "two hands" if grip.is_two_hand() else "one hand", (eye_of * hand).snapped(Vector3.ONE * 0.01), (eye_of * target).snapped(Vector3.ONE * 0.01), vm.get(&"_id"), cur.def.id if cur != null else &"-"]
			var drawn: Vector3 = animated.global_transform * (pair[2] as Vector3)
			worst.pixel = maxf(worst.pixel, camera.unproject_position(pair[1]).distance_to(camera.unproject_position(drawn)))
			worst.near = minf(worst.near, -(camera.global_transform.affine_inverse() * hand).z)
		# Both arms' bone chains (shoulder to elbow to wrist, metres in the world): a stretched arm is a longer chain.
		for side: String in ["R", "L"]:
			var up := skeleton.find_bone("UpperArm." + side)
			var low := skeleton.find_bone("LowerArm." + side)
			var wrist := skeleton.find_bone("Middle1." + side)
			if up < 0 or low < 0 or wrist < 0:
				continue
			var a := skeleton.get_bone_global_pose(up).origin
			var b := skeleton.get_bone_global_pose(low).origin
			var c := skeleton.get_bone_global_pose(wrist).origin
			worst.armlen = maxf(worst.armlen, (a.distance_to(b) + b.distance_to(c)) * skeleton.global_transform.basis.get_scale().x)
		var sets := _arm_sets(camera)
		if sets != 1:
			worst.sets = sets


## Visible arm sets near the eye: the pack's own, gs-player-char's view arms, a first-person figure.
func _arm_sets(camera: Camera3D) -> int:
	var found: Array = []
	for node in _client.find_children("*", "Node3D", true, false):
		var script: Script = node.get_script()
		var named := str(script.get_global_name()) if script != null else ""
		if named in ["AwViewArms", "GSPlayerViewArms"] and (node as Node3D).is_visible_in_tree() and (node as Node3D).global_position.distance_to(camera.global_position) < 2.0:
			found.append(node)
	return found.size()


## Waits (at most [param seconds]) until both hands hold still in the camera's frame, under 2 mm a drawn frame for
## 3 frames running, so a check measures the held pose and not the arms catching up to a snapped view.
func _hands_still(seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	var last: Array = []
	var calm := 0
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		await get_tree().create_timer(0.0).timeout
		var arms: Node3D = _client.get("view_arms")
		if arms == null or not _holding():
			calm = 0
			continue
		var skeleton := ((arms.get(&"arms") as GSPlayerViewArms).arms() as GSHumanoidFigure).skeleton()
		var camera: Camera3D = _client.get("player").camera
		var now: Array = []
		for bone: String in ["Middle1.R", "Middle1.L"]:
			now.append(camera.global_transform.affine_inverse() * (skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(bone)).origin))
		var moved := INF
		if last.size() == now.size():
			moved = maxf((now[0] as Vector3).distance_to(last[0]), (now[1] as Vector3).distance_to(last[1]))
		last = now
		calm = calm + 1 if moved < 0.002 else 0
		if calm >= 3:
			return true
	return false


func _holding() -> bool:
	var arms: Node3D = _client.get("view_arms")
	return arms != null and bool(arms.call(&"holding"))


func _near() -> float:
	return (_client.get("player").camera as Camera3D).near


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _seconds(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())
