@tool
extends "fc_player_build.gd"

const FcNewerApi := preload("fc_newer_api.gd")
## gs-player-char's first level with `GSHumanoidFigureBatch`.
const FIGURE_BATCH_LEVEL := 50
## gs-player-char's first level with `GSHumanoidFigure.resume`.
const FIGURE_RESUME_LEVEL := 97
## GSHumanoidFigure.Hold, and the carry script: named by path so a server does not compile the figure's closure.
const HOLD_NONE := 0
const HOLD_GUN := 1
const HOLD_MELEE := 2
const CARRY_SCRIPT := "res://addons/gs_player_char/nodes/gs_humanoid_carry.gd"
## The carry classes [method _carry_styles] raises to a high ready.
const LONG_GUNS: Array[StringName] = [&"rifle", &"smg", &"shotgun", &"sniper"]

## `cl_figure_batch`: 1 steps every body's figure of a frame in one `GSHumanoidFigureBatch.animate_all` (one native restore,
## upper and lower call for them all) between [method open_figure_batch] and [method close_figure_batch]; 0, or a
## gs-player-char before [constant FIGURE_BATCH_LEVEL], steps each figure where its body presents. The same poses either way.
static var figure_batch := true
static var _batch_script: Script = null
## `GSSimFcFigures` (gs-sim): the clip step of every body and the frame's queue of figure steps. Without it nobody's figure moves.
static var _figures: RefCounted = ClassDB.instantiate(&"GSSimFcFigures")


## Starts queueing the figure steps of this frame's presents (with [member figure_batch] and a gs-player-char that has it).
static func open_figure_batch() -> void:
	if figure_batch and _batch_script == null and GSAddonApi.build_level("gs_player_char") >= FIGURE_BATCH_LEVEL:
		_batch_script = FcNewerApi.script_of(&"GSHumanoidFigureBatch")
	if _figures != null:
		_figures.open(_batch_script if figure_batch else null)


## `cl_figure_budget_us`: microseconds a frame spends stepping figures in [method close_figure_batch]; the figures left carry to
## the next frame, each stepping once more with its own delta (a figure queued twice steps twice, so the time is never lost).
## 0 steps all of them at once. Default 1000: at 63 bots it cut p95 from about 20.9 to 19.5 ms.
static var figure_budget_usec := 1000
## `cl_figure_max_wait`: consecutive frames a carry may last before the whole queue is stepped anyway; 0 = no limit.
static var figure_max_wait := 4


## Steps every figure queued since [method open_figure_batch], each with its own speed and delta, until
## [member figure_budget_usec] is spent; the rest carry to the next frame.
# native-twin: GSSimFcFigures.close
static func close_figure_batch() -> void:
	if _figures != null:
		_figures.close(figure_budget_usec, figure_max_wait)


## Steps the figure alone, now or with the open batch.
# native-twin: GSSimFcFigures.step
func _step_figure(speed: float, delta: float) -> void:
	if _figures != null:
		_figures.step(self, speed, delta)


## True while the figure was skipped for a hidden body; the next frame shown resumes it fresh.
var _figure_frozen := false
## The dash and launch cooldowns and wall jumps in air last drawn; a rise in one is that move. -1 until seen.
var _move_dash := -1.0
var _move_launch := -1.0
var _move_walls := 0
## Moves handed to the figure since it was built, for the real-server suite.
var move_poses_drawn := {}  # untyped: gs-sim counts in it


## A vehicle seat's pose, or empty on foot. Written to the figure as well as the motion dictionary: the batched animation reads the figure's own flags.
# hot-script: one comparison a frame, writes animation flags only when the seat pose changes
func set_riding(pose: StringName) -> void:
	if pose == _riding:
		return
	_riding = pose
	# A driver is seated too: the figure draws the wheel pose only for a seated, driving body.
	var seated := pose == &"sit" or pose == &"drive"
	_figure_motion["seated"] = seated
	_figure_motion["driving"] = pose == &"drive"
	if figure != null:
		figure.seated = seated
		figure.driving = pose == &"drive"


## Tells the person how this player moves, and advances its clip. Client side. [b]From the drawn state[/b], the same one the body is placed from, so the stride matches the ground covered this frame.
## The weapon kind picks the arms: a gun, a melee weapon (a swing plays the slash over the legs), or empty hands.
# native-twin: GSSimFcFigures.animate
func _animate_figure(drawn: GSFpsState, delta: float) -> void:
	if _figures != null:
		_figures.animate(self, drawn, delta, AwWeaponNet.FIRE_SEQ_WRAP)


## The stride, kept by gs-sim: the last one, where and in which frame it was taken, and the share of the drawn speed covered.
var _stride_v := Vector3.ZERO
var _stride_from := Vector3.ZERO
var _stride_seeded := false
var _stride_scale := 1.0
var _stride_frame := -1


## The figure's hold for the weapon in hand; none until a gun's model is drawn.
# native-twin: GSSimFcFigures.hold
func _figure_hold() -> int:
	return _figures.hold(self) if _figures != null else HOLD_NONE


## The weapon in hand changed to [param id]: its hold, carry class and fist, looked up once here (called by gs-sim).
# hot-script: hook runs when the weapon in hand changes, not per frame
func _figure_take_up(id: StringName) -> void:
	var def := weapon_catalogue().get_def(id) if id != &"" else null
	var picked := HOLD_NONE
	if def != null:
		_figure_throws = def.slot == AwWeaponIds.thrown_slot()
		_figure_fist = grenade_fist(id)
		picked = HOLD_MELEE if _figure_throws or def.slot == AwWeaponIds.SLOT_MELEE else HOLD_GUN
	var was_gun := _figure_hold_kind == HOLD_GUN
	_figure_hold_id = id
	_figure_hold_kind = picked
	_figure_hold_wait = false
	if picked == HOLD_GUN:
		figure.carry.set_class(_carry_class(id))
		_figure_hold_waited = 0
		# The gun's model is built a few frames late: until it is in the hand the body shows empty hands, not the carry's
		# arms holding nothing. From another gun the hold stays.
		_figure_hold_wait = not was_gun and not _figure_gun_drawn()


## How far the hand closes on the grenade [param id], of a whole fist.
static func grenade_fist(id: StringName) -> float:
	return THIN_GRENADE_FIST.get(id, GRENADE_FIST)


## Whether the held gun's model is in the hand (or there is no model node to ask).
func _figure_gun_drawn() -> bool:
	# Your own body carries no gun model while you look through its eyes: waited for, its arms hung empty (and a kill view replayed them so).
	var model := held as AwWorldModel
	if figure.first_person != GSHumanoidOwnView.THIRD or model == null or not is_instance_valid(model):
		return true
	return bool(model.describe()["has_model"])


## True from a gun hold being chosen until its model is drawn ([method _figure_hold]).
var _figure_hold_wait := false
var _figure_hold_waited := 0
## How far the hand closes on a grenade, of a whole fist: its body is wider than a handle, and closed further the fingertips came through it.
const GRENADE_FIST := 0.15
## The thinner bodies, which a hand closes further on.
const THIN_GRENADE_FIST: Dictionary[StringName, float] = {&"flash": 0.35, &"incendiary": 0.3, &"smoke": 0.2}
## [method grenade_fist] of the thrown weapon in hand.
var _figure_fist := GRENADE_FIST
## True while the hand holds something thrown.
var _figure_throws := false


## The carry stance a gun is drawn in by others: the world model's own class for the gun ([method AwWorldModel.carry_class]), a rifle when the
## gun has no art. Without a chosen class the gun arm is drawn but the other hand never takes the foregrip, and the gun reads as held in one hand.
static func _carry_class(id: StringName) -> StringName:
	var klass: Variant = AwWorldModel.carry_class(AwWeaponArtTable.get_art(id))
	return klass if klass is StringName and load(CARRY_SCRIPT).for_class(klass) != null else &"rifle"


## Built once and shared by every figure (the styles are read, never written, by the carry).
static var _styles: Dictionary = {}  # made typed (StringName to the carry script) on first use, as class_styles needs  # perf-lint: allow untyped_array its element type is a script that is loaded by path
## [member _styles] for a body with its head bone high ([method _head_high]): the same stances, the aims brought up to its eye.
static var _styles_high: Dictionary = {}  # perf-lint: allow untyped_array its element type is a script that is loaded by path

## A body whose head bone rests over this, metres on a 1.8 m figure, is drawn in [member _styles_high]. The stock people's rests at about
## 1.0 m under a big head, the match bodies' (fc_swat, fc_military) at about 1.5 m.
const HEAD_HIGH_M := 1.25


## Whether [param fig]'s head bone rests over [constant HEAD_HIGH_M]. Once per body built.
# hot-script: once per body built.
static func _head_high(fig: Node3D, height: float) -> bool:
	var sk: Skeleton3D = fig.call(&"skeleton")  # perf-lint: allow dynamic_call once per body built
	var head := sk.find_bone("Head") if sk != null else -1
	if head < 0:
		return false
	var at := sk.get_bone_global_rest(head).origin
	var up: Node = sk
	while up != fig and up is Node3D:
		at = (up as Node3D).transform * at
		up = up.get_parent()
	return at.y > HEAD_HIGH_M * height / 1.8


## [method _carry_styles] for a body with its head bone high. The shared aims are heights for the stock people: on a match body they lowered the
## gun from the ready to the chest, 0.33 m under the head bone, when it aimed.
# hot-script: built once, on first use.
static func _carry_styles_high() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	if not _styles_high.is_empty():
		return _styles_high
	var out := _carry_styles().duplicate()  # perf-lint: allow alloc built once, on first use
	for kind: StringName in out:
		var c: Resource = out[kind]
		if kind == &"heavy" or (kind in LONG_GUNS and c.id != &"sniper"):
			c = c.duplicate()  # perf-lint: allow alloc built once, on first use
			# The sights just under the eye, the gun along the look; the fore-end stays within the support hand's reach.
			c.aim_grip = Vector3(0.05, 1.44 if kind == &"heavy" else 1.50, -0.20)
			c.aim_turn = Vector3(0.0, 8.0, 0.0)
			out[kind] = c
	_styles_high = out
	return _styles_high


## FC's own stances, for [member GSHumanoidCarryPose.class_styles]: a long gun carried high, a sidearm at a chest-high ready. The shared ready held
## the grip at the hip (0.78 m on a 1.8 m figure) with the muzzle forward, which from behind-right and in front read as a rifle hanging muzzle-up at
## the hip, and its aim (0.86 m) fired from the hip.
static func _carry_styles() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	if not _styles.is_empty():
		return _styles
	# class_styles is a Dictionary[StringName, GSHumanoidCarry]: an untyped one is refused by set(), so type it by the loaded script.
	_styles = Dictionary({}, TYPE_STRING_NAME, &"", null, TYPE_OBJECT, &"Resource", load(CARRY_SCRIPT))  # perf-lint: allow alloc built once, on first use
	var out := _styles
	for kind in LONG_GUNS:
		var c: Resource = load(CARRY_SCRIPT).for_class(kind)
		# Grip high and in, the stock in the shoulder pocket, the muzzle well across the chest so the gun elbow stands out past the
		# shoulder: held straighter and clamped under, a runner coming at you read thin (headless_figure_fit).
		c.ready_grip = Vector3(0.06, 1.27, -0.21)
		c.ready_turn = Vector3(-14.0, 50.0, 0.0)
		# The shared sprint grip (0.88 m) under the sprint's lean drew the gun at the hip, muzzle down across it, and the
		# support hand 0.12-0.18 m off the fore-end. Sprinting, the ready's high port a little lower.
		c.sprint_grip = Vector3(0.06, 1.16, -0.22)
		c.sprint_turn = Vector3(-12.0, 52.0, 0.0)
		if c.id == &"sniper":
			# The marksman and the sniper are held chest high, not at the hip (headless_figure_holds), and canted flat: the Rail Rifle's
			# top stands 0.19 m over the palm, so upright at that height it blocks the view over the shoulder (headless_figure_carry).
			# The aim pose stays the addon's: a shot blends to it, and higher than stock it lifts the gun over the shoulder.
			c.ready_grip = Vector3(0.11, 0.955, -0.24)
			c.ready_turn = Vector3(-2.0, 30.0, 75.0)
			c.sprint_grip = Vector3(0.12, 0.915, -0.25)
			c.sprint_turn = Vector3(-2.0, 30.0, 75.0)
			c.reload_grip = Vector3(0.10, 0.975, -0.26)
			c.reload_turn = Vector3(-6.0, 26.0, 20.0)
			c.swap_grip = Vector3(0.13, 0.895, -0.22)
			c.swap_turn = Vector3(-5.0, 24.0, 75.0)
		c.support = Vector3(0.0, 0.0 if c.id == &"sniper" else -0.02, -0.34 if c.id == &"sniper" else -0.42)
		if c.id != &"sniper":
			# At 1.30 m and 0.36 out the fore-end stood 0.11 m past the support hand's reach and the muzzle 0.3 m over the head bone aimed level;
			# fired 25 degrees up it stood 0.6 m over it, a stick through the helmet from behind and the support arm dragged across the face
			# (headless_figure_fit's rifle checks). Lower and in, at a stock person's cheek (match bodies: _carry_styles_high).
			c.aim_grip = Vector3(0.07, 1.12, -0.17)
			c.aim_turn = Vector3(0.0, 22.0, 0.0)
			# The gun and arms ride the chest's twist and the step's bob, or the upper body looks frozen over running legs.
			# Not the long stock: riding more, it stood over the shoulder.
			c.follow = 0.85
			c.run_sway = Vector3(0.045, 0.035, 9.0)
		# The gun follows the look at most 12 degrees up; the chest still bends with it (the shot's line is the eye's, not the
		# muzzle's). By name: a gs-player-char without pitch_up ignores it.
		c.set(&"pitch_up", 12.0)  # perf-lint: allow dynamic_call gs-player-char 107 API, once per style build
		if c.id != &"sniper":
			# The shared reload (0.76 m) and swap (0.58 m, 55 degrees down) drew every long gun's reload and deploy at the hip,
			# one-handed and muzzle down along the thigh (FC judge, real_match shotgun D4, smg D3/D4, rifle D6): both stay at the
			# chest, near level, the magazine well rolled toward the support hand (the shotgun, loaded through the port, rolls less).
			c.reload_grip = Vector3(0.10, 1.21, -0.24)
			c.reload_turn = Vector3(-8.0, 28.0, 12.0 if c.id == &"shotgun" else 24.0)
			c.swap_grip = Vector3(0.10, 1.10, -0.22)
			c.swap_turn = Vector3(-18.0, 28.0, 0.0)
		out[c.id] = c
	out[&"pistol"] = _sidearm_style()
	out[&"launcher"] = _launcher_style()
	out[&"heavy"] = _heavy_style()
	return out


## The minigun at the hip, in front of the body. The shared carry held the grip level with the spine, so the firing forearm
## ran behind the back and the housing through the belt, and a sprint hung the gun at the thigh.
static func _heavy_style() -> Resource:
	var c: Resource = load(CARRY_SCRIPT).for_class(&"heavy")
	c.ready_grip = Vector3(0.17, 1.06, -0.15)
	c.ready_turn = Vector3(-4.0, 18.0, 0.0)
	c.aim_grip = Vector3(0.16, 1.09, -0.14)
	c.aim_turn = Vector3(0.0, 12.0, 0.0)
	c.sprint_grip = Vector3(0.17, 1.02, -0.15)
	c.sprint_turn = Vector3(-10.0, 24.0, 0.0)
	# Capped: uncapped the gun swung up with the look, over the head on a short body.
	c.set(&"pitch_up", 5.0)  # perf-lint: allow dynamic_call gs-player-char 107 API, once per style build
	return c


## The rocket launcher, shouldered (gs-player-char 112 names it its own class; an older one reads it as the heavy hip carry and never looks this up).
## The heavy carry held it at the hip and sprinted it at the thigh, turned 30 degrees down and across: from behind one-handed with the bell to the
## floor, from in front a tube across the waist (FC judge, real_match launcher D1, D2).
static func _launcher_style() -> Resource:
	var c: Resource = load(CARRY_SCRIPT).for_class(&"launcher")
	c.ready_grip = Vector3(0.11, 1.40, -0.17)
	c.ready_turn = Vector3(0.0, 2.0, 0.0)
	c.aim_grip = Vector3(0.11, 1.41, -0.17)
	c.aim_turn = Vector3(0.0, 2.0, 0.0)
	c.sprint_grip = Vector3(0.11, 1.39, -0.17)
	c.sprint_turn = Vector3(6.0, 6.0, 0.0)
	# Reloading brings it down to the chest, still along the look: on the shoulder the firing hand sat 15 cm under the head bone and the
	# tube across the face. Barely turned: 16 degrees across with a drop read from in front as the tube snapping vertical (FC judge,
	# launcher D3, D4, lane B3).
	c.reload_grip = Vector3(0.12, 1.24, -0.23)
	c.reload_turn = Vector3(-4.0, 6.0, 2.0)
	c.swap_grip = Vector3(0.11, 1.30, -0.19)
	c.swap_turn = Vector3(0.0, 6.0, 0.0)
	c.set(&"pitch_up", 12.0)  # perf-lint: allow dynamic_call gs-player-char 107 API, once per style build
	return c


## The pistol and revolver carry, raised. The shared one held the grip at the belt (ready 0.76 m, turned 35 degrees down) and at port arms on a sprint
## (0.60 m, 65 degrees down): a probe measured the muzzle 32 degrees down at 0.50 m standing, 39 on a run and 74 degrees down at 0.14 m, by the knee,
## sprinting, and the aim fired from the hip (0.90 m).
static func _sidearm_style() -> Resource:
	var c: Resource = load(CARRY_SCRIPT).for_class(&"pistol")
	c.ready_grip = Vector3(0.06, 1.18, -0.34)
	c.ready_turn = Vector3(-8.0, 4.0, 0.0)
	c.aim_grip = Vector3(0.06, 1.38, -0.48)
	c.sprint_grip = Vector3(0.14, 1.28, -0.22)
	c.sprint_turn = Vector3(-10.0, 8.0, 0.0)
	c.reload_grip = Vector3(0.08, 1.12, -0.30)
	c.swap_grip = Vector3(0.14, 1.10, -0.22)
	c.swap_turn = Vector3(-18.0, 0.0, 0.0)
	return c


## Moves the camera from the eye to behind it, and draws the body where the eye is. Swept from the eye, not set: gs-core's [GSCameraProbe] pulls the camera in ahead of a wall it is swinging toward and eases it back out; a camera simply placed 2.6 m back spends every corner inside the corner.
## The body is placed on the drawn feet every frame, not left on this node: this node is moved by the tick, and a body drawn at the tick under a camera drawn per frame shakes.
func _place_third_person(drawn: GSFpsState, delta: float) -> void:
	if _tp_probe == null:
		_tp_probe = GSCameraProbe.new(camera.get_world_3d(), third_person_mask)
	_tp_probe.collision_mask = third_person_mask
	var pivot := view.global_position
	var wanted := pivot + camera.global_basis * THIRD_PERSON_OFFSET
	camera.global_position = _tp_probe.resolve(pivot, wanted, delta)

	if body_mesh != null:
		body_mesh.global_position = drawn.position
		_pose_body(drawn, drawn.yaw, delta)


## Whether the body is drawn sliding: the replicated slide timer (net_flags), for bots, humans and remote copies alike.
func _drawn_sliding(drawn: GSFpsState) -> bool:
	return (drawn.move_flags() & GSFpsState.Move.SLIDE) != 0 and drawn.mode == GSFpsState.Mode.GROUND


