@tool
extends "fc_player_build.gd"

const FcNewerApi := preload("fc_newer_api.gd")
## gs-player-char's first level with `GSHumanoidFigureBatch`.
const FIGURE_BATCH_LEVEL := 50
## gs-player-char's first level with `GSHumanoidFigure.resume`.
const FIGURE_RESUME_LEVEL := 97
## How far above its origin a drawn body looks for the floor to stand on, metres ([member GSHumanoidFigure.floor_reach]).
const FIGURE_FLOOR_REACH := 0.6  # under the 0.69 m crouched hull: nothing it stands under is in reach
## GSHumanoidFigure.Hold, and the carry script: named by path so a server does not compile the figure's closure.
const HOLD_NONE := 0
const HOLD_GUN := 1
const HOLD_MELEE := 2
const CARRY_SCRIPT := "res://addons/gs_player_char/nodes/gs_humanoid_carry.gd"
const HoldTuning := preload("fc_hold_tuning.gd")
## The carry classes [method _carry_styles] raises to a high ready.
const LONG_GUNS: Array[StringName] = [&"rifle", &"smg", &"shotgun", &"sniper"]

## `cl_figure_batch`: 1 steps every body's figure of a frame in one `GSHumanoidFigureBatch.animate_all` (one native restore,
## upper and lower call for them all) between [method open_figure_batch] and [method close_figure_batch]; 0, or a
## gs-player-char before [constant FIGURE_BATCH_LEVEL], steps each figure where its body presents. The same poses either way.
static var figure_batch := true
static var _batch_script: Script = null
## `GSSimFcFigures` (gs-sim): the clip step of every body and the frame's queue of figure steps. Without it nobody's figure moves.
static var _figures: RefCounted = ClassDB.instantiate(&"GSSimFcFigures")


static var _port_figures: Object = ClassDB.instantiate(&"GSSimFcLate") if ClassDB.class_exists(&"GSSimFcLate") else null

## Starts queueing the figure steps of this frame's presents (with [member figure_batch] and a gs-player-char that has it).
# native-twin: GSSimFcLate.open_figures
static func open_figure_batch() -> void:
	_port_figures.open_figures(preload("fc_player_figure.gd"))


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
	_figure_motion["seated"] = pose == &"sit" or pose == &"drive"
	_figure_motion["driving"] = pose == &"drive"
	if figure != null:
		figure.seated = _figure_motion["seated"]
		figure.driving = pose == &"drive"
		# The seat places a rider: the floor lift stood a gunner in a hatch on the vehicle's own hull box, half a metre up.
		figure.floor_reach = FIGURE_FLOOR_REACH if pose == &"" else 0.0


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
const THIN_GRENADE_FIST: Dictionary[StringName, float] = {&"flash": 0.42, &"incendiary": 0.3, &"smoke": 0.2}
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
## [member _styles_tall]: the match bodies' stances, and what [member _styles] is brought down from.
static var _styles_tall: Dictionary = {}  # perf-lint: allow untyped_array its element type is a script that is loaded by path
## [member _styles_tall] for a body with its head bone high ([method _head_high]): the same stances, the aims brought up to its eye.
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
	var out := _build_carry_styles_tall().duplicate()  # perf-lint: allow alloc built once, on first use
	for kind: StringName in out:
		var c: Resource = out[kind]
		if kind in LONG_GUNS:
			c = c.duplicate()  # perf-lint: allow alloc built once, on first use
			# Sights just under the eye, gun along the look, fore-end within the support hand's reach.
			c.aim_grip = Vector3(0.05, 1.48 if c.id == &"sniper" else 1.50, -0.20)
			c.aim_turn = Vector3(0.0, 8.0, 0.0)
			out[kind] = c
	_styles_high = HoldTuning.build_tuned_styles(out, "high:")
	return _styles_high


## The stock people's stances: [method _build_carry_styles_tall] brought down to their shoulders. All heights are on a 1.8 m figure: the stock body
## is a big head on a short trunk, its shoulder at 0.83 m, its chin near 0.96 m and its eye near 1.30 m (a match body's are far higher), so the
## tall heights, and anything over about 0.9 m, held every gun across its face. Ready under the shoulder, muzzle down and across; aim with the
## grip just ahead of the chin, so the sights come up to the eye.
static func _carry_styles() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	return _styles if not _styles.is_empty() else _build_carry_styles()


static func _build_carry_styles() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	_styles = _build_carry_styles_tall().duplicate()  # perf-lint: allow alloc built once, on first use
	for kind: StringName in _styles:
		var c: Resource = _styles[kind].duplicate()  # perf-lint: allow alloc built once, on first use
		if kind == &"heavy":
			# No higher than the chest: the crouch folds it, and a minigun held at the hip dragged its ammo box on the floor.
			# On the body's middle line and well ahead of it, barrels straight: 9 cm out to the right and close in, the support forearm
			# lay level across the belly to reach the gun's top (and the firing hand hung at the hip bone).
			_build_grips(c, Vector3(0.0, 0.64, -0.28), Vector3(0.0, 0.64, -0.28), Vector3(0.0, 0.62, -0.28))
			c.ready_turn = Vector3(-4.0, 0.0, 0.0)
			c.aim_turn = Vector3.ZERO
			c.sprint_turn = Vector3(-8.0, 0.0, 0.0)
		elif kind == &"launcher":
			# On the shoulder, its underside sunk a little into it: any higher it reads as held at the chin, and further out
			# than 0.19 m it hung beside the arm, resting on nothing.
			_build_grips(c, Vector3(0.195, 0.79, -0.20), Vector3(0.195, 0.80, -0.20), Vector3(0.195, 0.78, -0.20))
			c.reload_grip = Vector3(0.18, 0.70, -0.25)
			c.swap_grip = Vector3(0.22, 0.72, -0.21)
		elif kind == &"pistol":
			_build_grips(c, Vector3(0.09, 0.70, -0.30), Vector3(0.06, 1.10, -0.42), Vector3(0.15, 0.70, -0.24))
			c.reload_grip = Vector3(0.08, 0.74, -0.28)
			c.swap_grip = Vector3(0.14, 0.48, -0.20)
			c.swap_turn = Vector3(-55.0, 0.0, 0.0)
		else:
			# A low ready, the stock under the armpit, the muzzle down and across.
			# Aimed, the sights stand at the right eye; the Rail Rifle's grip is a little lower, its scope sits that much higher.
			var aim := Vector3(0.13, 1.04, -0.27) if c.id == &"sniper" else Vector3(0.12, 1.08, -0.28)
			_build_grips(c, Vector3(0.12, 0.66, -0.22), aim, Vector3(0.13, 0.63, -0.23))
			# The Rail Rifle keeps the tall style's flat cant, its grip just under the shoulder: at the others' 0.66 m its long barrel
			# pointed 20-30 degrees at the floor (FC judge, real_match charge_rifle round 8; headless_figure_carry run_rail).
			if c.id == &"sniper":
				c.ready_grip = Vector3(0.12, 0.80, -0.23)
				c.sprint_grip = Vector3(0.12, 0.78, -0.23)
			else:
				c.ready_turn = Vector3(-24.0, 46.0, 18.0)
				c.sprint_turn = Vector3(-28.0, 40.0, 26.0)
				# Held low, the gun arm needs the whole of the chest's twist and a longer stride sway to stay out past the shoulder
				# and swinging for whoever it runs at (headless_figure_carry run_rifle_wide).
				c.follow = 1.0
				c.run_sway = Vector3(0.045, 0.035, 14.0)
			c.aim_turn = Vector3(0.0, 8.0, 0.0)
			# Under the shoulder through the walk too: at 0.74 the thinner stock bodies' hand rode level with it (headless_figure_reload).
			c.reload_grip = Vector3(0.11, 0.70, -0.25)
			c.reload_turn = Vector3(-6.0, 26.0, 20.0)
			c.swap_grip = Vector3(0.15, 0.46, -0.18)
			c.swap_turn = Vector3(-50.0, 30.0, 0.0)
			if c.id == &"sniper":
				# Dipped a little from the ready, not hung: at 50 degrees down the Rail Rifle deployed aimed at the floor.
				c.swap_grip = Vector3(0.12, 0.74, -0.23)
				c.swap_turn = Vector3(-6.0, 30.0, 75.0)
			if c.id == &"rifle":
				# The addon's rifle climbs 13 degrees a shot, which put a run aimed up at 22-23 degrees, the line it has to stay under.
				c.kick_climb = 11.0
			if c.id == &"rifle" or c.id == &"sniper":
				# gs-sim 0.2.65 rocks the chest by these (5 and 7 degrees), which stood the Rail Rifle over the shoulder.
				c.body_kick = 2.0
		if kind != &"heavy" and kind != &"launcher":
			# The chin is just over the shoulder: following the look further than this, an aim up stood the hands over the face.
			_cap_aim(c, STOCK_PITCH_UP_DEG)
			# The crouch lift is added past that limit, so the tall styles' 20-30 degrees put the hands over a crouched face.
			c.set(&"crouch_lift", minf(float(c.get(&"crouch_lift")), STOCK_CROUCH_LIFT_DEG))  # perf-lint: allow dynamic_call same API, once per style build
		_styles[kind] = c
	# Here and not on the tall set: the grips above would write over a saved row.
	return HoldTuning.build_tuned_styles(_styles, "")


## A long gun's or sidearm's pitch cap. Where GameSpice Sim can (API 225) it holds only the grip's arc and the muzzle follows the whole look:
## capped whole, a rifle aimed level while its body looked up. Without it the cap is on both.
# hot-script: rules which pitch cap a stock style carries, once per style build
static func _cap_aim(c: Resource, deg: float) -> void:
	var split: bool = ClassDB.class_has_method(&"GSSimFigurePose", &"carry_caps_grip") and &"grip_pitch_up" in c
	c.set(&"grip_pitch_up" if split else &"pitch_up", deg)  # perf-lint: allow dynamic_call gs-player-char API by name, once per style build
	if split:
		c.set(&"pitch_up", 0.0)  # perf-lint: allow dynamic_call same API, once per style build


## The reload choreography by carry class (gs-sim reload kinds), 1 (magazine) where not named.
const RELOAD_KINDS: Dictionary = {&"pistol": 0, &"shotgun": 2, &"heavy": 3, &"launcher": 4}
## The furthest up a stock person's long gun or sidearm follows the look, degrees (match bodies: 12).
const STOCK_PITCH_UP_DEG := 6.0
## How much of the aim stance a look up or down brings to a long gun or sidearm (gs-player-char 193; an older one ignores it). From the low
## ready the rifle got no higher than level under a head tilted right back; at 0.8 the hands and the gun hid the face in a steep
## look up. The kinds not here: all of it.
const LOOK_RAISE: Dictionary = {&"rifle": 0.3, &"smg": 0.3, &"shotgun": 0.3}
## How much of it a shot not down the sights brings (gs-player-char 193): under the eye, and the Rail Rifle, whose top stands high over
## the palm, fires from its ready, or it blocks the view over the shoulder (headless_figure_carry run_rail).
const SHOT_RAISE: Dictionary = {&"rifle": 0.8, &"smg": 0.8, &"shotgun": 0.8, &"sniper": 0.0}
## The most a stock person's muzzle is lifted at a full crouch, degrees.
const STOCK_CROUCH_LIFT_DEG := 9.0


static func _build_grips(c: Resource, ready: Vector3, aim: Vector3, sprint: Vector3) -> void:
	c.ready_grip = ready
	c.aim_grip = aim
	c.sprint_grip = sprint


## FC's match-body stances, for [member GSHumanoidCarryPose.class_styles]: a long gun carried high, a sidearm at a chest-high ready. The shared ready held
## the grip at the hip (0.78 m on a 1.8 m figure) with the muzzle forward, which from behind-right and in front read as a rifle hanging muzzle-up at
## the hip, and its aim (0.86 m) fired from the hip.
static func _build_carry_styles_tall() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	if not _styles_tall.is_empty():
		return _styles_tall
	# class_styles is a Dictionary[StringName, GSHumanoidCarry]: an untyped one is refused by set(), so type it by the loaded script.
	_styles_tall = Dictionary({}, TYPE_STRING_NAME, &"", null, TYPE_OBJECT, &"Resource", load(CARRY_SCRIPT))  # perf-lint: allow alloc built once, on first use
	var out := _styles_tall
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
		_cap_aim(c, 12.0)
		if c.id != &"sniper":
			# The shared reload (0.76 m) and swap (0.58 m, 55 degrees down) drew every long gun's reload and deploy at the hip,
			# one-handed and muzzle down along the thigh (FC judge, real_match shotgun D4, smg D3/D4, rifle D6): both stay at the
			# chest, near level, the magazine well rolled toward the support hand (the shotgun, loaded through the port, rolls less).
			c.reload_grip = Vector3(0.10, 1.16, -0.24)
			c.reload_turn = Vector3(-8.0, 28.0, 12.0 if c.id == &"shotgun" else 24.0)
			c.swap_grip = Vector3(0.10, 1.10, -0.22)
			c.swap_turn = Vector3(-18.0, 28.0, 0.0)
		out[c.id] = c
	out[&"pistol"] = _sidearm_style()
	out[&"launcher"] = _launcher_style()
	out[&"heavy"] = _heavy_style()
	for kind: StringName in out:
		# How each kind reloads (gs-player-char reload_kind; by name, so an older one ignores it): a magazine and charging handle,
		# shells into the shotgun, a belt box for the machine guns, a rocket down the tube. Sidearms keep the plain magazine path:
		# the revolver shares their class, has no handle, and the choreography took its support hand 0.4 m off the gun.
		out[kind].set(&"reload_kind", RELOAD_KINDS.get(kind, 1))  # perf-lint: allow dynamic_call once per style build
		if kind == &"pistol" or kind in LONG_GUNS:
			out[kind].set(&"look_raise", LOOK_RAISE.get(kind, 1.0))  # perf-lint: allow dynamic_call same API, once per style build
			out[kind].set(&"shot_raise", SHOT_RAISE.get(kind, 1.0))  # perf-lint: allow dynamic_call same API, once per style build
	return out


## The minigun at the hip, in front of the body. The shared carry held the grip level with the spine, so the firing forearm
## ran behind the back and the housing through the belt, and a sprint hung the gun at the thigh. The support hand holds the
## housing's left side: on its top, with the gun out at the right, that forearm crossed the belly.
static func _heavy_style() -> Resource:
	var c: Resource = load(CARRY_SCRIPT).for_class(&"heavy")
	_build_grips(c, Vector3(0.06, 1.09, -0.24), Vector3(0.06, 1.10, -0.24), Vector3(0.06, 1.06, -0.24))
	c.ready_turn = Vector3(-4.0, 4.0, 0.0)
	c.aim_turn = Vector3(0.0, 4.0, 0.0)
	c.sprint_turn = Vector3(-10.0, 8.0, 0.0)
	c.support = Vector3(-0.20, -0.09, -0.18)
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


## The probe that keeps the third-person camera out of walls (gs-core's [GSCameraProbe]), made once by the first such frame.
func _make_third_person_probe() -> GSCameraProbe:
	_tp_probe = GSCameraProbe.new(camera.get_world_3d(), third_person_mask)
	return _tp_probe


## Whether the body is drawn sliding: the replicated slide timer (net_flags), for bots, humans and remote copies alike.
func _drawn_sliding(drawn: GSFpsState) -> bool:
	return (drawn.move_flags() & GSFpsState.Move.SLIDE) != 0 and drawn.mode == GSFpsState.Mode.GROUND


