extends Node3D

## Your own arms on gs-player-char's GSPlayerViewArms, holding the weapon where AwViewModel
## measured its grip. Absent below API 8: the view model draws its own hands then.

const NEEDS_LEVEL := 8
## Poses held with the firing hand alone.
const ONE_HAND: Array[StringName] = [&"melee", &"thrown", &"fists"]
## The hand pose (GSViewGrip.kind, gs-player-char's GSViewHandPoses) each weapon art pose closes into.
const POSE_KINDS := {&"rifle": &"rifle", &"pistol": &"pistol", &"heavy": &"launcher", &"melee": &"knife",
	&"thrown": &"grenade", &"fists": &"fists"}
## Weapons whose hands differ from their art pose's (a pump's fore-end, a scoped stock); edit or add ids.
static var hand_kinds := {&"shotgun": &"shotgun", &"drum_shotgun": &"shotgun", &"sniper": &"sniper",
	&"marksman": &"sniper", &"fists": &"fists", &"machine_pistol": FOREGRIP_SIDEARM, &"revolver": REVOLVER_SIDEARM,
	&"rifle": RIFLE_GRIP, &"launcher": LAUNCHER_TUBE}
## The machine pistol's hands: the pistol's firing hand and the vertical fore grip's support hand (palm in, thumb up) on its
## front grip. Held in the pistol's wrap, a fist sat on top of the front grip and read as a mitten (FC judge, 2026-12-11).
const FOREGRIP_SIDEARM := &"foregrip_sidearm"
## The revolver's hands: the pistol's, with the firing hand's last three fingers closed a quarter further round its long
## raked grip and the index hooked onto the trigger ([member revolver_firing]). In the pistol's firing hand the middle and
## ring tips hung 2.4 to 2.8 cm off the grip in the air and the index ran straight forward under the guard (FC judge, revolver
## round 4 D1: "fingers not wrapped, no trigger finger"; headless_viewarms measures the tips against the drawn mesh).
const REVOLVER_SIDEARM := &"revolver_sidearm"
## Curls laid over the pistol's firing hand for [constant REVOLVER_SIDEARM] (degrees per joint, GSViewHandPoses keys).
## The middle and ring stop on the handle's far side (headless_viewarms' wrap check): closed further their tips crossed its line.
static var revolver_firing := {&"index": Vector3(60.0, 70.0, 40.0), &"middle": Vector3(86.0, 92.0, 26.0),
	&"ring": Vector3(80.0, 97.0, 40.0), &"pinky": Vector3(60.0, 67.0, 70.0)}
## Curls laid over gs-player-char's shotgun firing hand (its stock wrist): the last three fingers' first joints opened and
## their last joints eased. The stock wrap drove the tips 4 mm through the wrist to its wrong side, so the glove read as a
## flat paddle bent through the receiver; closing it further only went deeper (9 mm). These wrap round its far side, 6 mm
## clear (FC judge, shotgun D1, 2026-12-17; headless_viewarms' wrap and mesh-contact checks for the shotgun).
static var shotgun_firing := {&"middle": Vector3(72.0, 88.0, 44.0), &"ring": Vector3(80.0, 92.0, 50.0),
	&"pinky": Vector3(86.0, 96.0, 56.0)}
## The rifle's hands: the rifle pose with the firing hand's last three fingers closed round the pistol grip
## ([member rifle_firing]). In the shared rifle pose their last joints stood straight across the grip's face and read as an
## open hand once the reload's tilt brought it out from under the HUD (FC judge, rifle, lane B3 2026-12-18). Its own kind so
## the other rifle-pose guns keep theirs.
const RIFLE_GRIP := &"rifle_grip"
## Curls laid over the rifle pose's firing hand for [constant RIFLE_GRIP] (degrees per joint, GSViewHandPoses keys).
## Closed to the handle's far side and no further: at (86, 92, 52) / (84, 94, 56) the tips crossed its line in the reload's
## tilt (headless_viewarms, rifle reload wrap).
static var rifle_firing := {&"middle": Vector3(84.0, 90.0, 42.0), &"ring": Vector3(82.0, 92.0, 46.0),
	&"pinky": Vector3(78.0, 90.0, 56.0), &"spread": 0.0}
## The shotgun's support hand on the pump: from its left side and under it, the fingers forward and up over its top so they
## show to the eye. gs-player-char's round-the-pump hand lay palm up under the fore-end with its fingers closed out of sight
## up the far side, a flat open glove (FC judge, shotgun D2, lane B3 2026-12-18).
static var shotgun_support := {&"fingers": Vector3(0.35, 0.55, 0.75), &"palm": Vector3(0.55, 0.8, 0.0),
	&"thumb": Vector3(30.0, 30.0, 20.0), &"index": Vector3(62.0, 74.0, 44.0), &"middle": Vector3(70.0, 82.0, 50.0),
	&"ring": Vector3(76.0, 88.0, 54.0), &"pinky": Vector3(80.0, 92.0, 58.0), &"spread": 8.0}
## The rocket launcher's hands: the launcher's firing hand on its pistol grip and the rifle's support hand cradling the tube
## ahead of it. Its tube has no fore grip, and the launcher pose's vertical fore-grip hand sat under the pistol grip beside
## the firing glove, both stacked under the gun (FC judge, launcher D2, lane B3 2026-12-18).
const LAUNCHER_TUBE := &"launcher_tube"
## Degrees the launcher's support hand turns round the tube onto its eye-side flank ([method _roll_tube_hand]); 0 holds it palm up.
static var tube_support_roll := 80.0
## Degrees every other two-handed kind's support hand turns round the barrel onto the flank that faces the eye ([method
## _roll_tube_hand]; 0 or a missing kind holds it palm up under the fore-end). One rule for every long gun: palm up under the
## handguard, the glove sat below the receiver at the gun's drawn depth and only the sleeve showed (FC judge rm14: lmg D2,
## smg D1, rifle D3, "no support hand on the gun"). The shotgun's pump hand has its own pose ([member shotgun_support]).
static var support_rolls := {&"rifle": 40.0, RIFLE_GRIP: 40.0}
## Nearest a held grip comes to the eye (metres), so a pistol's hand does not fill the view: the sidearm's art holds it about
## 0.26 m out, where life-size hands covered a fifth of the screen and hid the pistol (real_match 2026-12-02). A long gun's
## grip (about 0.57 m) is beyond it, so only a sidearm's hands are set back.
const HANDS_MIN_DISTANCE := 0.36
## The same down the sights: an aimed gun's grip comes to the eye on purpose, and held at the hip's distance an aimed
## sniper's frame was enlarged until its forend sat 1.57 m from the shoulder, past the arm (headless_viewarms, 2026-12-02); at 0.2, 1.34 m; at 0.1, 1.20 m (the arm is 1.09). Only the wrist setback is kept.
const AIMED_HANDS_MIN_DISTANCE := 0.0
## A sidearm's aimed minimum: at 0 a derringer's grip came 0.07 m from the eye down the sights and its glove filled the
## screen (owner's real-match frame, 2026-12-02). A pistol's two hands meet at the grip, so no forend outreaches the arm.
static var aimed_sidearm_min_distance := 0.28
## How many times larger the gun is drawn than the life-size arms that hold it make it look (the arms' share of the view is 1 / this).
## The old view lens gave it (viewmodel_fov 54 drew the guns about 2.3 times up while the arms stayed life size); the lens is now
## the tuned reference one, so the arms are drawn this many times smaller (held_scale / it) so they keep the gun's proportion.
## At 1.6 the art's grips (about 0.68 m out in life terms) were at the end of the shrunk arms' reach: straight, stretched
## arms from the screen's corners (real_match judge, 2026-12-02). At 1 the grips sit at a bent arm's reach, and the hands,
## which would then be too large, are drawn by [member hand_gun_ratio] instead.
static var hands_gun_ratio := 1.0
## The same for the hands alone: how many times larger the gun is drawn than life-size hands would make it look. At 1.6 each
## glove was as wide as the pistol's slide is long (the judge's "mitten hands", about twice a believable size); at 3 the
## hands were lost inside the grips and the rifle looked held by two bare poles (real_match, 2026-12-02).
static var hand_gun_ratio := 0.9
## Added to it with real hands (gs-player-char 28), whose wrist sits this far behind the grip the fingers close on:
## at 0.3 alone an aimed revolver's wrist came 0.041 m from the eye, inside the camera's near plane (0.04 still 0.048).
static var real_hand_setback := 0.06
## Nearest a hand's wrist comes to the eye along the view (metres, gs-player-char 30's GSPlayerViewArms.hand_min_depth): a reload that pulls the launcher to the chest, or a wall that pushes the gun
## back, slides the hand out along the gun instead of into the camera's near plane (0.05); at 0 a launcher reload's support fingers came 0.012 m from the eye. 0 is off.
## A derringer reloaded against a wall (its push tips the breech to the eye) drew the loading glove 2.5 views wide at 0.1 and
## 1.56 at 0.16 (headless_viewarms_swap); a hip grip sits at HANDS_MIN_DISTANCE (0.36) or more, so only such a hand is moved.
static var hand_min_depth := 0.28
## The same down the sights ([method _process] eases to it with the aim): an aimed rifle's grip hand is nearer than the hip's floor on purpose.
static var aimed_hand_min_depth := 0.1
## The two-handed sidearm support hand (pistol, machine pistol, revolver), laid over gs-player-char's pistol support pose:
## the fingers run forward round the front of the firing hand instead of down the grip, half closed and a little apart. The
## stock pose's fingers pointed down, so its wrist rode up beside the slide and the back of a closed fist hid the gun (FC
## judge, real_match 2026-12-11: "mitten" support hands). Edit any key of a GSViewHandPoses hand.
static var sidearm_support := {&"fingers": Vector3(0.3, -0.3, 0.9), &"index": Vector3(56.0, 70.0, 44.0),
	&"middle": Vector3(60.0, 78.0, 46.0), &"ring": Vector3(66.0, 82.0, 50.0), &"pinky": Vector3(58.0, 70.0, 52.0), &"spread": 11.0}
## GSPlayerViewArms' own hand size, for a weapon whose profile does not say.
const DEFAULT_HAND_SCALE := 0.45
const FcTeamBodies := preload("fc_team_bodies.gd")
const Fallback := preload("fc_view_arms_fallback.gd")
## gs-player-char level with long sleeves, glove_colour and the shared arms-only filter (GSPlayerViewArms.not_arm).
const SLEEVES_LEVEL := 55
## [method GSViewArmsMaterial.set_sleeve_camo].
const CAMO_LEVEL := 100
## gs-player-char 84 turns each hand by its own axes (GSViewGrip.grip_forward); fc-weapons 62 gives the firing hand's on a bolt.
const HAND_AXES_LEVEL := 84
const BOLT_HAND_LEVEL := 62
## gs-player-char level that draws a registered body's own first-person arms whole ([method arms_of]).
const OWN_ARMS_LEVEL := 61
## A glove colour set by hand for a body (body id -> colour), over [method glove_for]'s. Empty: every body's glove is its sleeve's
## hue lightened. Edit or add ids.
static var team_gloves: Dictionary[StringName, Color] = {}
## The glove's brightness (HSV value) and its share of the sleeve's saturation ([method glove_for]). 4a4232 and 7a6449 drew
## the hands as dark brown blobs against a black rifle and wood (FC judge, rifle/LMG/SMG "glove too dark"); b09c78 (value
## 0.69, saturation 0.32 from the tan sleeve's 0.40) read as a glove with its knuckles in the real-match light, but its pads
## and seams washed out to a flat pale grey under the sun (FC judge, B5a round 1: revolver D2 "no leather or knuckle detail").
const GLOVE_VALUE := 0.6
const GLOVE_SATURATION := 0.8
## The glove's own leather: a warm brown (hue, saturation, value) apart from both the sleeve's grey-green and skin, so it
## reads as a glove in the sun and keeps its seams (FC judge B9: lmg glove read as flesh, revolver glove flat grey).
const GLOVE_LEATHER := Color(0.36, 0.25, 0.17)
## Team bodies whose own model shows bare forearms (fc_military's rolled-up shirt): their first-person arms keep the
## shirt's short sleeve and the wearer's skin to the glove, as the third-person body shows, instead of a long sleeve.
## Edit or add ids. Empty: fc_military's bare forearms filled the view as flat orange tubes in every FC judge pass
## (2026-12-02), so in first person it wears the sleeve too.
static var team_bare_forearms: Dictionary[StringName, bool] = {}

## cl_pose_debug: draws the grip sockets, hand targets and arm bones over the view.
static var debug_pose := false
## cl_fp_hand_scale: multiplies the held-hand size of every weapon (1 leaves the profile's).
static var hand_scale_mult := 1.0
## Per weapon id, a further multiplier on its held-hand size ([method follow_model]); edit or add ids. The revolver's
## sidearm hands (fc-weapons' tier size floored at the family's) drew a glove 1.7 to 1.8 times the gun's length, a mitten
## the revolver perched on (FC judge rm14, revolver D1/D2).
static var hand_scale_by_id := {&"revolver": 0.78}
## cl_fp_forearm_scale: multiplies the held-forearm size of every weapon.
static var forearm_scale_mult := 1.0
## cl_fp_scope_arms_hide: aim fraction the scoped arms hide at, for every weapon (-1: each weapon's own).
static var scope_arms_hide_override := -1.0
## cl_fp_hold_depth: share of the viewmodel_fov magnification given back as distance (AwViewModel.hands_depth_comp).
## At 1 the gun sat 1.5 m out at its 90-degree size, small behind arms drawn a quarter metre from the eye; 0 keeps it at the authored 0.55 m.
static var hold_depth_comp := 0.0
## cl_fp_max_lean: cap on how far the arms lean to a hand target, for every weapon (-1: each weapon's own).
static var max_lean_override := -1.0
## The arms' depth drawn at the gun's ([method drawn_depth]); off draws them in front of the whole gun, as before.
static var draw_at_gun_depth := true
const SLEEVE_DRAB := Color("5c6445")
## The first-person sleeve of the tan multicam team bodies (fc_swat, fc_military), and its camouflage tones (light, brown, near black): the arms matched the
## body's own tan cloth, not the woodland patches on olive they were drawn in (FC judge round 7, "FP sleeves/gloves woodland vs tan multicam body").
const SLEEVE_TAN := Color("5e5238")
const CAMO_TAN: Array[Color] = [Color("6f633f"), Color("3b2f1d"), Color("1c190f")]
## The bodies that wear [constant SLEEVE_TAN] below [constant BODY_SLEEVES_LEVEL]; edit or add ids.
static var tan_bodies: Dictionary[StringName, bool] = {&"fc_swat": true, &"fc_military": true}
## gs-player-char level whose sleeve and camo tones are sRGB colours drawn as named. Below it they were read raw and drawn
## lighter, so [constant SLEEVE_TAN] (5e5238) came out a pale desert tan.
const BODY_SLEEVES_LEVEL := 111
## Each team body's first-person sleeve and camouflage tones (sleeve, light, brown, near black), sampled from its own atlas
## (the arm's cloth, quantized): the one tan sleeve drew desert camo beside the military's grey-green digital pattern and the
## SWAT's darker multicam (FC judge 2026-12-17, 16 of 16 configs). Edit or add ids; a body not here wears [constant SLEEVE_DRAB].
static var body_sleeves: Dictionary[StringName, PackedColorArray] = {
	&"fc_military": PackedColorArray([Color("383f38"), Color("605c41"), Color("252b2b"), Color("2b230e")]),
	&"fc_swat": PackedColorArray([Color("57452f"), Color("635a51"), Color("3b2824"), Color("202624")]),
}
## The support elbow's direction (the arms' frame, left arm): down under the fore-end, a little out and back. Mirroring the
## firing elbow put it out to the left, and a two-hand gun's support forearm and sleeve crossed the view to its handguard.
static var support_elbow_pole := Vector3(0.25, -1.5, -0.1)
## The support forearm's girth (length kept): at the kit's girth its sleeve, near the eye, filled a corner of the view.
## 1 since gs-player-char fits the sleeves to the real hands (GSPlayerViewArms.sleeve_fit).
static var support_forearm_girth := 1.0
## The held arms' girth (gs-player-char 64's GSPlayerViewArms.arm_girth, length kept) on top of the sleeve fit: at 1 the
## forearm entering from the view's bottom corner was a wide tube under the gun (FC FFA judge, 2026-12-02). At 0.85 the
## knife's sleeve was still 2-3x the glove's wrist where it left the screen (FC knife judge 2026-12-18 run 7, 8 of 8).
static var arm_girth := 0.74
## The forearm's girth at the wrist against the elbow's (GSPlayerViewArms.forearm_taper): a straight tube read as a pipe
## ending in a glove; tapered, the sleeve closes onto the cuff (0.72: at 0.8 the wrist end still stepped out of the glove).
static var forearm_taper := 0.72

var arms: GSPlayerViewArms = null
var body: Node3D = null
var _grip: GSViewGrip = null
var _own_lean := 0.4
## The game whose `fp_arms` rule (fc_fp_arms) may put one arm set on everybody; null keeps the player's own.
var rules: Object = null
var _arm_set: Array = []
## [wear key, look] of the side's body the arms last wore ([method team_look]).
var _team_set: Array = []
var _boxes: Dictionary = {}
## How many times further off than the hands frame the weapon is drawn ([method drawn_depth]); the arms draw their depth at it.
var _depth := 1.0
## The held art's pose, from the last [signal AwViewModel.hands_reached].
var _pose: StringName = &""
var _look_override := false
## The empty hide filter and grip, held so a frame builds neither.
var _no_hide_fn := Callable()
## gs-player-char's arms-only filter (GSPlayerViewArms.not_arm, level 55), or the empty one below it.
var _arms_only_fn := Callable()
var _sleeves := false
var _kick_model := 0
var _kick := false
## Which of the newer GSPlayerViewArms knobs (and the body's knife windup) this build has, asked once at mount rather than
## by name every frame.
var _has_min_depth := false
var _has_draw_depth := false
var _has_debug_pose := false
var _has_throw_grip := false
var _has_bolt_grip := false
var _body_windup := false
## Whether the firing hand turns with a turn-bolt's handle as it works it ([constant HAND_AXES_LEVEL], [constant BOLT_HAND_LEVEL]).
var _bolt_axes := false
const _NO_GRIP: Dictionary = {}
## The look and view layer the arms' meshes were last put on ([method put_on_layer]); a rebuild makes new meshes.
var _layered_look: GSHumanoidLook = null
var _layered_layer := -1
var _layered_built := false
## Keeps the arms drawable ([Fallback]).
var fallback := Fallback.new()


static func available() -> bool:
	return GSAddonApi.build_level("gs_player_char") >= NEEDS_LEVEL


## Puts a view model's hands on [param body]'s camera: AwViewModel's own when there is no API, else these arms under [param parent].
static func mount(parent: Node, model: AwViewModel, body: Node3D, look: GSHumanoidLook, p_rules: Object = null) -> Node3D:
	if not available() or not model.has_signal(&"hands_reached"):
		return null
	model.show_arms = false
	var mounted := new()
	mounted.name = "ViewArms"
	mounted.body = body
	mounted.rules = p_rules
	parent.add_child(mounted)
	mounted.arms = GSPlayerViewArms.new()
	mounted.arms.name = "ViewArms"
	mounted.add_child(mounted.arms)
	# Tuned before it is built: the girth is baked into the mesh at build.
	tune(mounted.arms)
	# Dressed before it is built too: an FFA look never takes the override rebuild, and built undressed it kept the kit's
	# short sleeves (a bare skin tube to the elbow) all match.
	dress_for(mounted.arms, look)
	mounted.arms.build(look, 1.8)
	mounted.fallback.prepare = prepare_rig
	mounted._own_lean = mounted.arms.max_lean
	mounted._look_override = mounted.arms.has_method(&"set_look_override")
	mounted._has_min_depth = &"hand_min_depth" in mounted.arms
	mounted._has_draw_depth = &"draw_depth" in mounted.arms
	mounted._has_debug_pose = &"debug_pose" in mounted.arms
	mounted._has_throw_grip = &"throw_grip" in mounted.arms
	mounted._has_bolt_grip = &"bolt_grip" in mounted.arms and &"cycle_grip" in mounted.arms
	mounted._body_windup = body != null and &"windup" in body
	mounted._bolt_axes = GSAddonApi.build_level("gs_player_char") >= HAND_AXES_LEVEL and GSAddonApi.build_level("fc_weapons") >= BOLT_HAND_LEVEL
	mounted._sleeves = GSAddonApi.build_level("gs_player_char") >= SLEEVES_LEVEL
	if mounted._sleeves:
		mounted._arms_only_fn = Callable(mounted.arms, &"not_arm")  # perf-lint: allow dynamic_call gs-player-char 55 API, once per mount
	size_model(mounted.arms, model)
	model.hands_reached.connect(mounted._on_hands)
	return mounted


func _on_hands(anchor: Node3D, grip: Vector3, fore: Vector3, pose: StringName) -> void:
	var one := pose in ONE_HAND
	_pose = pose
	_depth = drawn_depth(anchor)
	if _grip == null or _grip.anchor != anchor or _grip.is_two_hand() == one:
		_grip = GSViewGrip.one_hand(anchor, grip) if one else GSViewGrip.two_hand(anchor, grip, fore)
		arms.set_held(_grip)
	_grip.grip = grip
	if not one:
		_grip.support = fore
	var model: AwViewModel = body.weapons.view_model() if body != null and body.weapons != null else null
	# A knife's handle is inside the fist and against the wrist, so keeping the arm out of its box swung the elbow
	# out flat beside the eye (anim_review's T-pose); a blade held in one hand has no forend to clear.
	_grip.bounds = AABB() if pose == &"melee" else weapon_bounds(model, _boxes)
	fit_fingers(_grip, pose, model, body.weapons.current_art() if body != null and body.weapons != null else null)
	if not one:
		_grip.support_kind = GSViewHandPoses.MAGAZINE if _holds_magazine(model) else &""
	if _bolt_axes and not one:
		_roll_tube_hand(anchor)
	if _bolt_axes:
		_turn_bolt_hand(model, anchor)
		_close_bolt_hands(model)


## Whether the reload has a magazine in the support hand now (fc-weapons' [method AwViewModelHands.support_holds_magazine]), so the
## glove closes on it instead of keeping the fore-end's fingers (FC judge B9: the smg and rifle reload hand floated closed on air).
func _holds_magazine(model: AwViewModel) -> bool:
	return model != null and model.has_method(&"support_holds_magazine") and bool(model.call(&"support_holds_magazine"))  # perf-lint: allow dynamic_call fc-weapons API, one call a frame


## The launcher's support hand rolled [member tube_support_roll] degrees round the tube onto the flank that faces the eye,
## palm in toward the tube's middle: palm up under the wide tube it showed only its edge under the tube and read as no hand
## at all, both gloves stacked at the pistol grip (FC judge, launcher D1, lane B3 2026-12-18). The other long guns turn by
## [member support_rolls]; a kind without a roll keeps the gun's up.
func _roll_tube_hand(anchor: Node3D) -> void:
	var held: Variant = _grip  # untyped: the per-hand axes are gs-player-char 84, checked once at mount
	var roll: float = tube_support_roll if _grip.kind == LAUNCHER_TUBE else float(support_rolls.get(_grip.kind, 0.0))
	if _grip.support_kind != &"" or roll == 0.0:
		held.support_up = Vector3.INF
		return
	var camera := get_viewport().get_camera_3d() if get_viewport() != null else null
	var eye := anchor.global_transform.affine_inverse() * camera.global_position if camera != null else Vector3.ZERO
	# The palm faces away from the eye's side: the hand sits on the flank toward the eye, its palm turned to the tube (a turn
	# round the forward, -Z, by a positive angle tips the up toward +X).
	var away := 1.0 if eye.x < _grip.support.x else -1.0
	held.support_up = _grip.up.normalized().rotated(_grip.forward.normalized(), deg_to_rad(roll) * away)


## The hands' closing on a turn-bolt's knob (fc-weapons' bolt_grip_amount), set with each frame's hands: the
## model's own arms are hidden and never reach these fields.
func _close_bolt_hands(model: AwViewModel) -> void:
	if model == null or not _has_bolt_grip or not model.has_method(&"bolt_grip_amount"):  # perf-lint: allow dynamic_call fc-weapons 63 API, cheap guard
		return
	arms.set(&"bolt_grip", model.bolt_grip_amount())  # perf-lint: allow dynamic_call checked once at mount, fc-weapons 63
	arms.set(&"cycle_grip", model.cycle_grip_amount())  # perf-lint: allow dynamic_call same gate


## The firing hand turned with a turn-bolt's handle while it works it, back to the gun's own axes on the grip: before it,
## the fist kept the grip's angle on the knob, the knuckles through the scope's rear bell (fc-bolt-fp-arms-1).
func _turn_bolt_hand(model: AwViewModel, anchor: Node3D) -> void:
	var held: Variant = _grip  # untyped: the per-hand axes are gs-player-char 84, checked once at mount
	var forward := model.bolt_hand_forward() if model != null else Vector3.INF
	if not forward.is_finite():
		held.grip_forward = Vector3.INF
		held.grip_up = Vector3.INF
		return
	var to_anchor := anchor.global_transform.basis.orthonormalized().inverse()
	held.grip_forward = (to_anchor * forward).normalized()
	held.grip_up = (to_anchor * model.bolt_hand_up()).normalized()


## Dresses [param rig] for the worn [param look] before it is built: a team body's long sleeves and gloves
## ([member team_gloves]), sleeves without them on anything else but a [member team_bare_forearms] body. The kill view's dress for its killer.
static func dress_for(rig: GSPlayerViewArms, look: GSHumanoidLook) -> void:
	if GSAddonApi.build_level("gs_player_char") < SLEEVES_LEVEL or look == null:
		return
	_dress_rig(rig, look.body)


## Dresses the kill view's [param rig] for its killer's [param look] as [method _process] dresses the live view's own
## arms: a team body ([param worn], with no server arm set on) shows only its arms and hands, anything else its whole
## mesh. Without it the replay drew a team killer's collar and chest rig over the gun, unlike the arms they had held.
static func dress_killer(rig: GSPlayerViewArms, look: GSHumanoidLook, worn: bool) -> void:
	if GSAddonApi.build_level("gs_player_char") >= SLEEVES_LEVEL:
		rig.hide_vertex_fn = Callable(rig, &"not_arm") if worn else Callable()  # perf-lint: allow dynamic_call gs-player-char 55 API, once per build
	dress_for(rig, look)


## Tunes and dresses [param rig] for [param look] before a build: the mount's first build and the fallback's stock rebuild.
static func prepare_rig(rig: GSPlayerViewArms, look: GSHumanoidLook) -> void:
	tune(rig)
	dress_for(rig, look)


## Sets [param rig]'s first-person tuning, once per built rig: the live view's arms and the kill view's (the killer's
## arms over the replay) are tuned alike, or the replay drew a different, longer pair of arms than the player had held.
static func tune(rig: GSPlayerViewArms) -> void:
	if &"support_elbow_pole" in rig:
		rig.support_elbow_pole = support_elbow_pole
	if &"support_forearm_girth" in rig:
		rig.support_forearm_girth = support_forearm_girth
	if &"hand_min_depth" in rig:
		rig.hand_min_depth = hand_min_depth
	if &"arm_girth" in rig:
		rig.arm_girth = arm_girth
	if &"forearm_taper" in rig:
		rig.forearm_taper = forearm_taper
	# gs-player-char 71: a weapon swap changes the grip, the box and the fingers in one _on_hands call, and the arms
	# solved for the next weapon jumped there in one frame (the rifle and charge-rifle draws, the pistol holster).
	if &"swap_ease" in rig:
		rig.swap_ease = 0.15
	_build_sidearm_poses(rig)
	# gs-player-char 64 keeps a stretched shoulder out of view and lengthens the upper arm instead, within this cap: the 0.3 default
	# left the shotgun, minigun and marksman hands 0.06-0.28 m short of their grips (headless_viewarms, 2026-12-03).
	rig.reach_extend_max = 0.7
	# The aimed attachments (a foregrip, a scope rail) put a hand 2.0-2.15 life sizes near the eye; past 3.5 it is drawn smaller as before.
	rig.hand_max_life = 3.5
	rig.held_scale /= hands_gun_ratio
	# Split and rounded twice (gs-player-char 43): once still drew the kit's octagonal sleeve as a faceted tube with a
	# sawtooth cuff at the eye (FC judge, marksman/sniper sleeves). Built once per body mesh.
	if &"sleeve_smooth_levels" in rig:
		rig.sleeve_smooth_levels = 2


## The sidearm poses, built once when the rig is tuned: the pistol's support hand wraps the grip
## ([member sidearm_support]) and the machine pistol holds its front grip ([constant FOREGRIP_SIDEARM]).
static func _build_sidearm_poses(rig: GSPlayerViewArms) -> void:
	if &"hand_poses" in rig and (rig.hand_poses as Dictionary).has(&"pistol"):
		var pistol := (rig.hand_poses[&"pistol"] as Dictionary).duplicate()
		var support := (pistol.get(&"support", {}) as Dictionary).duplicate()
		support.merge(sidearm_support, true)
		pistol[&"support"] = support
		rig.hand_poses[&"pistol"] = pistol
		if (rig.hand_poses as Dictionary).has(&"launcher"):
			rig.hand_poses[FOREGRIP_SIDEARM] = {&"firing": (pistol[&"firing"] as Dictionary).duplicate(),
				&"support": ((rig.hand_poses[&"launcher"] as Dictionary)[&"support"] as Dictionary).duplicate()}
		var firing := (pistol[&"firing"] as Dictionary).duplicate()
		firing.merge(revolver_firing, true)
		rig.hand_poses[REVOLVER_SIDEARM] = {&"firing": firing, &"support": support.duplicate()}
	if &"hand_poses" in rig and (rig.hand_poses as Dictionary).has(&"shotgun"):
		var shotgun := (rig.hand_poses[&"shotgun"] as Dictionary).duplicate()
		var grip := (shotgun.get(&"firing", {}) as Dictionary).duplicate()
		grip.merge(shotgun_firing, true)
		shotgun[&"firing"] = grip
		var pump := (shotgun.get(&"support", {}) as Dictionary).duplicate()
		pump.merge(shotgun_support, true)
		shotgun[&"support"] = pump
		rig.hand_poses[&"shotgun"] = shotgun
	if &"hand_poses" in rig and (rig.hand_poses as Dictionary).has(&"rifle"):
		var rifle := (rig.hand_poses[&"rifle"] as Dictionary).duplicate()
		var closed := (rifle.get(&"firing", {}) as Dictionary).duplicate()
		closed.merge(rifle_firing, true)
		rifle[&"firing"] = closed
		rig.hand_poses[RIFLE_GRIP] = rifle
		if (rig.hand_poses as Dictionary).has(&"launcher"):
			var tube := (rig.hand_poses[&"launcher"] as Dictionary).duplicate()
			tube[&"support"] = ((rifle.get(&"support", {}) as Dictionary)).duplicate()
			# The tube's pistol grip is held as the rifle's: the launcher pose's firing fingers stood splayed under the trigger
			# guard beside the grip (FC judge, launcher D2, lane B3 2026-12-18).
			tube[&"firing"] = closed.duplicate()
			rig.hand_poses[LAUNCHER_TUBE] = tube


## Tells [param model] the drawn size of [param rig]'s arms ([method tune]d). The hands frame scales the gun's grips
## about the eye to where arms of that size reach them (same place on screen); told the size before the shrink, it
## set the grips for arms 1.6 times longer. Both distances are life-size arm lengths (a hand's share of the view, a
## wrist's setback behind its fingers): kept at life size, an aimed sniper's frame stopped scaling at 0.26 m and its
## support grip sat past the shrunk arm's reach. [param aim] (0 at the hip, 1 down the sights) eases the nearest grip
## from [constant HANDS_MIN_DISTANCE] to [constant AIMED_HANDS_MIN_DISTANCE] ([member aimed_sidearm_min_distance] in [param pose] pistol).
static func size_model(rig: GSPlayerViewArms, model: AwViewModel, aim: float = 0.0, pose: StringName = &"") -> void:
	if model == null or not &"hands_scale" in model:
		return
	model.hands_scale = rig.held_scale
	var aimed := aimed_sidearm_min_distance if pose == &"pistol" else AIMED_HANDS_MIN_DISTANCE
	var nearest := lerpf(HANDS_MIN_DISTANCE, aimed, clampf(aim, 0.0, 1.0))
	model.hands_min_distance = (nearest + (real_hand_setback if rig.real_hands else 0.0)) / hands_gun_ratio
	# fc-weapons 64: the frame also keeps the hands as deep as the arms keep the wrists, so the arms never slide a hip
	# grip's hand off it (the revolver's low-right grip met the 0.42 m distance only 0.252 m deep, judge round 11 D1).
	# The frame places grips and the arms floor wrists, and a real hand's wrist sits its setback nearer the eye than the
	# grip it closes on: a grip held exactly at the floor had its wrist pushed out by a hand, and the curled fingers closed
	# 3.8 cm in front of the revolver's handle (headless_viewarms handle loop, revolver round 7).
	if &"hands_min_depth" in model:
		var floor_depth := lerpf(hand_min_depth, aimed_hand_min_depth, clampf(aim, 0.0, 1.0))
		model.hands_min_depth = (floor_depth + (real_hand_setback if rig.real_hands else 0.0)) / hands_gun_ratio


## Real fingers (gs-player-char 27): which grip [param grip] closes into, held in [param pose] on [param art], and the
## gun's axes it closes round, from [param model]'s art grip.
static func fit_fingers(grip: GSViewGrip, pose: StringName, model: AwViewModel, art: Resource) -> void:
	if not "kind" in grip:
		return
	grip.kind = hand_kind(pose, art)
	var held: Dictionary = model.art_hand_grip() if model != null else _NO_GRIP  # perf-lint: allow untyped_array fc-weapons returns an untyped Dictionary, once per weapon
	var to_anchor := grip.anchor.global_transform.basis.orthonormalized().inverse()
	var f: Vector3 = (to_anchor * (held.get("forward", Vector3.ZERO) as Vector3)).normalized()
	var u: Vector3 = (to_anchor * (held.get("up", Vector3.ZERO) as Vector3)).normalized()
	# A grenade's art forward is its own up (the fuse): no gun axis to close round, so the view's own.
	var axes := f.is_normalized() and u.is_normalized() and absf(f.dot(u)) < 0.9
	grip.forward = f if axes else Vector3.FORWARD
	grip.up = u if axes else Vector3.UP


## The hand pose [param art] is held in: its id's in [member hand_kinds], else its art pose's ([constant POSE_KINDS]),
## else a rifle's.
static func hand_kind(pose: StringName, art: Resource) -> StringName:
	var id: StringName = art.get(&"id") if art != null else &""
	if hand_kinds.has(id):
		return hand_kinds[id]
	return POSE_KINDS.get(pose, &"rifle")


## How many times further off than [param anchor] the weapon is drawn: the hands frame is the drawn gun (its sibling "Animated") shrunk about the eye to life size so life-size arms reach it, which put
## the arms at a third of the gun's depth, in front of all of it: no finger wrapped behind a grip and the support palm and sleeve drew over the gun. [member GSPlayerViewArms.draw_depth] draws the
## arms' depth that much further (same pixels). 1 for any other anchor.
static func drawn_depth(anchor: Node3D) -> float:
	if anchor == null or anchor.name != &"HandsFrame" or not anchor.is_inside_tree():
		return 1.0
	var animated := anchor.get_parent().get_node_or_null(^"Animated") as Node3D
	if animated == null:
		return 1.0
	var s := animated.global_basis.y.length() / maxf(anchor.global_basis.y.length(), 0.000001)
	return s if is_finite(s) and s >= 1.0 else 1.0


## The drawn weapon's box in the frame [signal AwViewModel.hands_reached] gives its points in, which the arms keep
## their elbows out of. That frame is often a bare marker (HandsFrame) with no mesh for gs-player-char to measure,
## but its points are the animated node's, so the weapon is measured there. [param boxes] keeps each weapon's own box.
static func weapon_bounds(model: AwViewModel, boxes: Dictionary) -> AABB:
	var weapon: Node3D = model.weapon_node() if model != null else null
	if weapon == null or not weapon.is_inside_tree():
		return AABB()
	var animated: Node3D = weapon
	while animated.get_parent() != model and animated.get_parent() is Node3D:
		animated = animated.get_parent() as Node3D
	if animated.get_parent() != model:
		return AABB()
	var key := weapon.get_instance_id()
	if not boxes.has(key):
		if boxes.size() > 32:
			boxes.clear()
		# An art with its own clearance box (an L-shaped single mesh whose bounds take in the air behind the grip) names it.
		var art_box: AABB = model.art_clear_box()
		boxes[key] = art_box if art_box.has_volume() else GSViewGrip.one_hand(weapon, Vector3.ZERO).bounds_local()
	var box: AABB = boxes[key]
	if not box.has_volume():
		return AABB()
	return (animated.global_transform.affine_inverse() * weapon.global_transform) * box


## The look the server's `fp_arms` rule draws on every player's arms (a stock set, seeded by its value); null for
## each player's own. [param memo] keeps it one object, since the rig rebuilds whenever the drawn look is a new one.
static func arm_set_look(p_rules: Object, memo: Array) -> GSHumanoidLook:
	var set_id := int(p_rules.call(&"rule", "fp_arms")) if p_rules != null and p_rules.has_method(&"rule") else 0
	if set_id <= 0:
		return null
	if memo.size() != 2 or int(memo[0]) != set_id:
		memo.assign([set_id, GSHumanoidLook.stock(set_id)])
	return memo[1] as GSHumanoidLook


## The arms of the body [param p_body] wears as its side's (fc_team_bodies.gd), or null off a team body. [param memo] keeps it one object.
## [param memo] holds [wear key, arms look, worn body id]. They are the worn body's own mesh and painted texture (gs-player-char
## [constant OWN_ARMS_LEVEL]: the shoulder cut scaled to that body's arm, both faces drawn, the hands' lens and depth).
static func team_look(p_body: Object, memo: Array) -> GSHumanoidLook:
	if p_body == null:
		return null
	var team := int(p_body.get(&"team"))
	var id := int(p_body.get(&"player_id"))
	var avatar := p_body.get(&"avatar") as GSAvatar
	var wear := FcTeamBodies.wear_key(team, id, avatar)
	if wear == "":
		return null
	if memo.size() != 3 or String(memo[0]) != wear:
		var worn := FcTeamBodies.look_of(avatar, FcTeamBodies.look_key(id), team, id)
		memo.assign([wear, arms_of(worn), worn.body])
	return memo[1] as GSHumanoidLook


## [param worn]'s first-person arms: the worn body itself, tinted to the side as its third-person body is. Below gs-player-char
## [constant OWN_ARMS_LEVEL] a registered body's arms tore at the shoulder, so the stock kit's arms stand in.
static func arms_of(worn: GSHumanoidLook) -> GSHumanoidLook:
	var out := worn.copy()
	if GSAddonApi.build_level("gs_player_char") < OWN_ARMS_LEVEL:
		out.body = &"matt"
	return out


## Dresses [param arms] for [param worn_body] (a team body's, or the player's own) before a look override rebuilds
## them ([method _dress_rig]).
func _dress(worn_body: StringName) -> void:
	if not _sleeves:
		return
	_dress_rig(arms, worn_body)


## One dress per body for the live view and the kill view alike: sleeves on all but a [member team_bare_forearms] body,
## its [method glove_for] colour. The live view gave a team body's gloves only on a team
## and the kill view by body, so an FFA hand changed from olive to brown between them (FC shotgun judge, glove flicker).
## The first-person glove of [param body_id]: its [member team_gloves] colour, else its sleeve's hue (tan on a
## [method sleeve_for]) at [constant GLOVE_VALUE], so the hand stands off a dark gun and wood
## and still belongs to the sleeve it comes out of.
static func glove_for(body_id: StringName) -> Color:
	if team_gloves.has(body_id):
		return team_gloves[body_id]
	return GLOVE_LEATHER


## The first-person sleeve colour of [param body_id]: its [member body_sleeves] one, below [constant BODY_SLEEVES_LEVEL]
## [constant SLEEVE_TAN] on a [member tan_bodies] body, else [constant SLEEVE_DRAB].
static func sleeve_for(body_id: StringName) -> Color:
	if GSAddonApi.build_level("gs_player_char") >= BODY_SLEEVES_LEVEL:
		return body_sleeves[body_id][0] if body_sleeves.has(body_id) else SLEEVE_DRAB
	return SLEEVE_TAN if tan_bodies.get(body_id, false) else SLEEVE_DRAB


static func _dress_rig(rig: GSPlayerViewArms, body_id: StringName) -> void:
	var bare: bool = team_bare_forearms.get(body_id, false)
	# Every look but a bare-forearm body wears sleeves: an FFA player's own look in short sleeves drew a flat, untextured
	# skin tube from the cuff to the elbow (FC judge, rifle/pistol/sniper forearm defects).
	rig.long_sleeves = not bare
	# The addon's default sleeve (2b2f2a) read as a black pipe under the real-match light (FC judge, marksman/sniper arms): a mid olive drab.
	rig.sleeve_colour = sleeve_for(body_id)
	var level := GSAddonApi.build_level("gs_player_char")
	if level >= BODY_SLEEVES_LEVEL and body_sleeves.has(body_id):
		var tones: PackedColorArray = body_sleeves[body_id]
		(GSViewArmsMaterial as Object).call(&"set_sleeve_camo", tones[0], tones[1], tones[2], tones[3])  # perf-lint: allow dynamic_call gs-player-char 100 API, once per dress
	elif level >= CAMO_LEVEL and tan_bodies.get(body_id, false):
		(GSViewArmsMaterial as Object).call(&"set_sleeve_camo", SLEEVE_TAN, CAMO_TAN[0], CAMO_TAN[1], CAMO_TAN[2])  # perf-lint: allow dynamic_call gs-player-char 100 API, once per dress
	# Bare forearms end in the wearer's own skin (no tan glove against an orange arm: FC judge, glove/skin mismatch).
	rig.glove_colour = Color(0, 0, 0, 0) if bare else glove_for(body_id)


## Puts every mesh under [param node] on render [param layer] alone (0 leaves them as they are).
static func put_on_layer(node: Node, layer: int) -> void:
	if node == null or layer <= 0:
		return
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = 1 << (layer - 1)
	for child: Node in node.get_children():
		put_on_layer(child, layer)


## The arms on the view model's layer, again after each rebuild: near a wall AwViewOverlay draws only that layer over
## the world, so arms left on layer 1 stayed behind the wall while the gun was drawn over it and the hands vanished
## for seconds at a time (the atrium real-match judge's blocker, 2026-12-12).
func _layer_arms(model: AwViewModel) -> void:
	if model == null:
		return
	var built := not arms.building()
	if arms.look == _layered_look and model.view_layer == _layered_layer and built == _layered_built:
		return
	_layered_look = arms.look
	_layered_layer = model.view_layer
	_layered_built = built
	put_on_layer(arms, model.view_layer)


## Holding, follows the whole look like the drawn weapon, so pitch never takes the grip out of reach; empty-handed
## (a downed crawl), by yaw only. Hidden with the view model or a scope.
func _process(delta: float) -> void:
	var camera: Camera3D = body.camera if body != null else null
	if camera == null or arms == null:
		return
	var model: AwViewModel = body.weapons.view_model() if body.weapons != null else null
	# Built fresh every frame: setting only position and rotation keeps last frame's scale, and the kick (a
	# conjugate through the scaled weapon anchor) carries a little, so the arms grew to giant gloves over a match.
	var pitch := camera.global_rotation.x if holding() else 0.0
	var place := Transform3D(Basis.from_euler(Vector3(pitch, camera.global_rotation.y, 0.0)), camera.global_position)
	# The shoulders ride the recoil with the gun (fc-weapons API 50): held still while the hands kicked, the forearm swung into the gun on every shot.
	if model != null and holding() and _kicks_hands(model):
		var kick: Transform3D = model.call(&"hands_kick")  # perf-lint: allow dynamic_call fc-weapons 50 API, has_method cached per view model
		place = kick * place
		place.basis = place.basis.orthonormalized()
	global_transform = place
	follow_model(arms, model, _depth, _pose, _own_lean, _has_min_depth, _has_draw_depth)
	_layer_arms(model)
	visible = model != null and model.visible and not model.arms_hidden_by_scope() and body.is_alive()
	if _look_override:
		var over := arm_set_look(rules, _arm_set)
		var team := team_look(body, _team_set) if over == null else null
		# Only a team body's arms are drawn, so no collar or chest rises into the bottom of the view as the clip breathes.
		# Set before the override, which rebuilds the mesh with it.
		arms.hide_vertex_fn = _arms_only_fn if team != null else _no_hide_fn
		# Dressed by the body drawn: a team body's id, else the override's or the player's own (an FFA look's gloves too).
		var drawn: GSHumanoidLook = over if over != null else arms.own_look
		_dress(_team_set[2] if team != null else (drawn.body if drawn != null else &""))
		arms.set_look_override(over if over != null else team)
	if _has_debug_pose and arms.debug_pose != debug_pose:
		arms.debug_pose = debug_pose
	var v: Vector3 = body.controller.state.velocity
	# The knife's and empty hands' sprint stride: the view model works out how much shows and where in it.
	if model != null:
		arms.run = model.run_amount()
		arms.run_phase = model.run_phase()
	# The knife throw's wind-back turns the knife fist into the throw's pinch.
	if _has_throw_grip:
		var windup: float = body.windup if _body_windup else -1.0
		arms.throw_grip = clampf(windup, 0.0, 1.0) if windup >= 0.0 else 0.0
	if not fallback.tick(arms, model, camera, _depth if draw_at_gun_depth and holding() else 1.0):
		set_process(false)
		return
	arms.tick(Vector2(v.x, v.z).length(), delta)


## The per-frame fit of [param rig] to the weapon [param model] holds, for the live view and the kill view alike: the
## hands frame's size and aim, the arms' drawn depth at the gun's ([param depth], [method drawn_depth]), the art's hand
## and forearm sizes and lean ([param own_lean] when the art has none). The kill view set none of it, so the killer's
## arms drew at a third of the gun's depth with the rig's default hand size: giant hands over a weapon that seemed to
## float beyond them (owner footage f300, 2026-12-05). [param has_min_depth] and [param has_draw_depth] are asked once.
static func follow_model(rig: GSPlayerViewArms, model: AwViewModel, depth: float, pose: StringName, own_lean: float,
		has_min_depth: bool, has_draw_depth: bool) -> void:
	if model != null:
		model.hands_depth_comp = hold_depth_comp
		var aim := model.aim_fraction()
		size_model(rig, model, aim, pose)
		if has_min_depth:
			rig.hand_min_depth = lerpf(hand_min_depth, aimed_hand_min_depth, clampf(aim, 0.0, 1.0))
	if has_draw_depth:
		rig.draw_depth = depth if draw_at_gun_depth else 1.0
	if model == null:
		return
	# fc-weapons 40 (requires.floor.json has 43) has all three art_* reads.
	var own := model.art_hand_scale()
	var art: Variant = model.get(&"_art")
	var by_id := float(hand_scale_by_id.get(art.id, 1.0)) if art != null else 1.0
	rig.hand_scale = (own if own > 0.0 else DEFAULT_HAND_SCALE) * by_id * hand_scale_mult * hands_gun_ratio / hand_gun_ratio
	var fore := model.art_forearm_scale()
	rig.forearm_scale = (fore if fore > 0.0 else 1.0) * forearm_scale_mult
	model.scope_arms_hide_override = scope_arms_hide_override
	var lean := model.art_max_lean()
	rig.max_lean = max_lean_override if max_lean_override >= 0.0 else (lean if lean >= 0.0 else own_lean)


## Whether [param model] has hands_kick (fc-weapons API 50; the floor is lower), asked once per view model.
func _kicks_hands(model: AwViewModel) -> bool:
	var id := model.get_instance_id()
	if id != _kick_model:
		_kick_model = id
		_kick = model.has_method(&"hands_kick")  # perf-lint: allow dynamic_call once per view model
	return _kick


func holding() -> bool:
	return arms != null and arms.shown and _grip != null and _grip.is_valid()
