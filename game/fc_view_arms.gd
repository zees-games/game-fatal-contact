extends Node3D

## Your own arms on gs-player-char's GSPlayerViewArms, holding the weapon where AwViewModel
## measured its grip. Absent below API 8: the view model draws its own hands then.

const GloveCuff := preload("fc_glove_cuff.gd")
const GripCurl := preload("fc_grip_curl.gd")
const ArmsLayer := preload("fc_arms_layer.gd")
const NEEDS_LEVEL := 8
## Poses held with the firing hand alone.
const ONE_HAND: Array[StringName] = [&"melee", &"thrown", &"fists"]
## The hand pose (GSViewGrip.kind, gs-player-char's GSViewHandPoses) each weapon art pose closes into.
## A heavy gun's firing hand is the rifle's closed one: the launcher pose's fingers stood open off the grip.
const POSE_KINDS := {&"rifle": &"rifle", &"pistol": &"pistol", &"heavy": FOREGRIP_RIFLE, &"melee": &"knife",
	&"thrown": &"grenade", &"fists": &"fists"}
const FcModern := preload("fc_modern.gd")
## Weapons whose hands differ from their art pose's (a pump's fore-end, a scoped stock); edit or add ids.
static var hand_kinds := {&"shotgun": &"shotgun", &"drum_shotgun": FOREGRIP_RIFLE, &"beamer": FOREGRIP_RIFLE, &"sniper": &"sniper",
	&"marksman": RIFLE_GRIP, &"fists": &"fists", &"machine_pistol": FOREGRIP_SIDEARM, &"revolver": REVOLVER_SIDEARM,
	&"rifle": RIFLE_GRIP, &"launcher": LAUNCHER_TUBE}
## The machine pistol's hands: the pistol's firing hand and the vertical fore grip's support hand (palm in, thumb up) on its
## front grip. Held in the pistol's wrap, a fist sat on top of the front grip and read as a mitten (FC judge).
const FOREGRIP_SIDEARM := &"foregrip_sidearm"
## The revolver's hands: the pistol's, with the firing hand's last three fingers closed a quarter further round its long raked grip and the index
## hooked onto the trigger ([member revolver_firing]).
const REVOLVER_SIDEARM := &"revolver_sidearm"
## Curls laid over the pistol's firing hand for [constant REVOLVER_SIDEARM] (degrees per joint, GSViewHandPoses keys).
## The middle and ring stop on the handle's far side (headless_viewarms' wrap check): closed further their tips crossed its line.
## The palm turns onto the backstrap and sits a centimetre higher, so the web of the hand is behind the grip and not beside it.
static var revolver_firing := {&"index": Vector3(60.0, 70.0, 40.0), &"middle": Vector3(86.0, 92.0, 26.0),
	&"ring": Vector3(80.0, 97.0, 40.0), &"pinky": Vector3(60.0, 67.0, 70.0),
	&"palm": Vector3(-0.88, 0.0, 0.47), &"centre": Vector3(0.0, 0.078, 0.024)}
## A long gun held by a pistol grip and a vertical fore grip (the heavy guns, the drum shotgun, the beamer): the rifle's closed firing hand and the launcher pose's fore-grip hand.
const FOREGRIP_RIFLE := &"foregrip_rifle"
## The rifle's hands: the rifle pose with the firing hand's last three fingers closed round the pistol grip ([member rifle_firing]). In the shared
## rifle pose their last joints stood straight across the grip's face and read as an open hand once the reload's tilt brought it out from under the
## HUD (FC judge, rifle, lane B3). Its own kind so the other rifle-pose guns keep theirs.
const RIFLE_GRIP := &"rifle_grip"
## Curls laid over the rifle pose's firing hand for [constant RIFLE_GRIP] (degrees per joint, GSViewHandPoses keys).
## Closed to the handle's far side and no further: at (86, 92, 52) / (84, 94, 56) the tips crossed its line in the reload's
## tilt (headless_viewarms, rifle reload wrap).
static var rifle_firing := {&"middle": Vector3(84.0, 90.0, 42.0), &"ring": Vector3(82.0, 92.0, 46.0),
	&"pinky": Vector3(78.0, 90.0, 56.0), &"spread": 0.0}
## The shotgun's support hand on the pump: from its left side and under it, the fingers forward and up over its top so they
## show to the eye. gs-player-char's round-the-pump hand lay palm up under the fore-end with its fingers closed out of sight
## up the far side, a flat open glove (FC judge, shotgun D2, lane B3).
static var shotgun_support := {&"fingers": Vector3(0.35, 0.55, 0.75), &"palm": Vector3(0.55, 0.8, 0.0),
	&"thumb": Vector3(30.0, 30.0, 20.0), &"index": Vector3(62.0, 74.0, 44.0), &"middle": Vector3(70.0, 82.0, 50.0),
	&"ring": Vector3(76.0, 88.0, 54.0), &"pinky": Vector3(80.0, 92.0, 58.0), &"spread": 8.0}
## The rocket launcher's hands: the launcher's firing hand on its pistol grip and the rifle's support hand cradling the tube
## ahead of it. Its tube has no fore grip, and the launcher pose's vertical fore-grip hand sat under the pistol grip beside
## the firing glove, both stacked under the gun (FC judge, launcher D2, lane B3).
const LAUNCHER_TUBE := &"launcher_tube"
## Degrees the launcher's support hand turns round the tube onto its eye-side flank ([method _roll_tube_hand]); 0 holds it palm up.
static var tube_support_roll := 92.0
## Degrees every other two-handed kind's support hand turns round the barrel onto the flank that faces the eye ([method _roll_tube_hand]; 0 or a
## missing kind holds it palm up under the fore-end). One rule for every long gun: palm up under the handguard, the glove sat below the receiver at
## the gun's drawn depth and only the sleeve showed (FC judge rm14: lmg D2, smg D1, rifle D3, "no support hand on the gun").
static var support_rolls := {&"rifle": 40.0, RIFLE_GRIP: 40.0}
## A sidearm's aimed minimum: at 0 a derringer's grip came 0.07 m from the eye down the sights and its glove filled the
## screen (owner's real-match frame). A pistol's two hands meet at the grip, so no forend outreaches the arm.
static var aimed_sidearm_min_distance := 0.28
## How many times larger the gun is drawn than the life-size arms that hold it make it look (the arms' share of the view is 1 / this). The old view
## lens gave it (viewmodel_fov 54 drew the guns about 2.3 times up while the arms stayed life size); the lens is now the tuned reference one, so the
## arms are drawn this many times smaller (held_scale / it) so they keep the gun's proportion.
static var hands_gun_ratio := 1.0
## The same for the hands alone: how many times larger the gun is drawn than life-size hands would make it look. At 1.6 each
## glove was as wide as the pistol's slide is long (the judge's "mitten hands", about twice a believable size); at 3 the
## hands were lost inside the grips and the rifle looked held by two bare poles (real_match).
static var hand_gun_ratio := 0.9
## Added to it with real hands (gs-player-char 28), whose wrist sits this far behind the grip the fingers close on:
## at 0.3 alone an aimed revolver's wrist came 0.041 m from the eye, inside the camera's near plane (0.04 still 0.048).
static var real_hand_setback := 0.06
## Nearest a hand's wrist comes to the eye along the view (metres, gs-player-char 30's GSPlayerViewArms.hand_min_depth): a reload that pulls the
## launcher to the chest, or a wall that pushes the gun back, slides the hand out along the gun instead of into the camera's near plane (0.05); at 0 a
## launcher reload's support fingers came 0.012 m from the eye. 0 is off.
static var hand_min_depth := 0.28
## The same down the sights ([method _process] eases to it with the aim): an aimed rifle's grip hand is nearer than the hip's floor on purpose.
static var aimed_hand_min_depth := 0.1
## The two-handed sidearm support hand (pistol, revolver), laid over gs-player-char's pistol support pose: the palm faces the grip from the left and
## a little back, so the fingers close over the front of the firing hand's and the thumb lies forward along the frame. With the palm square to
## the gun the eye saw only the flat back of a fist beside the grip.
static var sidearm_support := {&"fingers": Vector3(0.45, 0.1, 0.9), &"palm": Vector3(0.9, 0.1, -0.45),
	&"centre": Vector3(0.0, 0.06, 0.036), &"index": Vector3(48.0, 74.0, 44.0), &"middle": Vector3(54.0, 80.0, 46.0),
	&"ring": Vector3(58.0, 84.0, 50.0), &"pinky": Vector3(56.0, 78.0, 52.0), &"spread": 5.0}
const FcTeamBodies := preload("fc_team_bodies.gd")
const FcPaths := preload("fc_paths.gd")
const FcNativePhases := preload("fc_native_phases.gd")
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
## A glove colour set by hand for a body (body id -> colour), over [constant GLOVE_COYOTE]. Edit or add ids.
static var team_gloves: Dictionary[StringName, Color] = {}
## The third-person bodies' glove (fc-player-classes' "glove" tile, 0.34 0.29 0.215, no team dye), its value lifted to 0.55 because
## the first-person glove shader darkens the creases and edges. Never derived from the sleeve: an olive sleeve made a green glove.
const GLOVE_COYOTE := Color(0.55, 0.469, 0.348)
## Team bodies whose own model shows bare forearms (fc_military's rolled-up shirt): their first-person arms keep the shirt's short sleeve and the
## wearer's skin to the glove, as the third-person body shows, instead of a long sleeve. Edit or add ids. Empty: fc_military's bare forearms filled
## the view as flat orange tubes in every FC judge pass , so in first person it wears the sleeve too.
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
## [constant SLEEVE_DRAB]'s camouflage tones (light, brown, dark green). The addon's own near black (0f120b) covered a third of the sleeve with
## black holes under a real map's light.
const CAMO_DRAB: Array[Color] = [Color("857d55"), Color("625338"), Color("4a543b")]
## The three tones [method _name_camo] last gave each sleeve colour, one per column.
static var _camo_named: Dictionary[Color, Basis] = {}
## The first-person sleeve of the tan multicam team bodies (fc_swat, fc_military), and its camouflage tones (light, brown, near black): the arms matched the
## body's own tan cloth, not the woodland patches on olive they were drawn in (FC judge round 7, "FP sleeves/gloves woodland vs tan multicam body").
const SLEEVE_TAN := Color("5e5238")
const CAMO_TAN: Array[Color] = [Color("6f633f"), Color("3b2f1d"), Color("1c190f")]
## The bodies that wear [constant SLEEVE_TAN] below [constant BODY_SLEEVES_LEVEL]; edit or add ids.
static var tan_bodies: Dictionary[StringName, bool] = {&"fc_swat": true, &"fc_military": true}
## gs-player-char level whose sleeve and camo tones are sRGB colours drawn as named. Below it they were read raw and drawn
## lighter, so [constant SLEEVE_TAN] (5e5238) came out a pale desert tan.
const BODY_SLEEVES_LEVEL := 111
## The least brightness (HSV value) of any sleeve tone: under it a patch in shadow drew black beside the lit glove.
const SLEEVE_TONE_LEAST := 0.27
## Each team body's first-person sleeve tones (sleeve, light, brown, dark): its atlas cloth at 0.81 of sampled sRGB, as the addon draws a sleeve 1.8x brighter in linear light
## ([code]GSViewArmsTeamMaterial.SLEEVE_VALUE[/code]; raw samples drew pale khaki with cream blotches), muted to olive and tan (teal or orange reads as another uniform), lifted at the same
## hue to [constant SLEEVE_TONE_LEAST]. Edit or add ids; a body not here wears [constant SLEEVE_DRAB].
static var body_sleeves: Dictionary[StringName, PackedColorArray] = {
	&"fc_military": PackedColorArray([Color("444529"), Color("525233"), Color("46402b"), Color("40452c")]),
	&"fc_swat": PackedColorArray([Color("494739"), Color("585039"), Color("4a4433"), Color("45453a")]),
}
## The support elbow's direction (the arms' frame, left arm): down under the fore-end, a little out and back. Mirroring the
## firing elbow put it out to the left, and a two-hand gun's support forearm and sleeve crossed the view to its handguard.
static var support_elbow_pole := Vector3(0.25, -1.5, -0.1)
## The support forearm's girth (length kept): at the kit's girth its sleeve, near the eye, filled a corner of the view.
## 1 since gs-player-char fits the sleeves to the real hands (GSPlayerViewArms.sleeve_fit).
static var support_forearm_girth := 1.0
## The held arms' girth (gs-player-char 64's GSPlayerViewArms.arm_girth, length kept) on top of the sleeve fit: at 1 the
## forearm entering from the view's bottom corner was a wide tube under the gun (FC FFA judge). At 0.85 the
## knife's sleeve was still 2-3x the glove's wrist where it left the screen.
static var arm_girth := 0.74
## The forearm's girth at the wrist against the elbow's (GSPlayerViewArms.forearm_taper): a straight tube read as a pipe
## ending in a glove, tapered, the sleeve closes onto the cuff. 0.72 while the glove's own cuff did not follow the forearm;
## since fc_glove_cuff.gd makes it, that much taper only made the forearm a stick.
static var forearm_taper := 0.88

static var _follower: Object = null
static var _follower_asked := false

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
## The empty hide filter.
var _no_hide_fn := Callable()
## gs-player-char's arms-only filter (GSPlayerViewArms.not_arm, level 55), or the empty one below it.
var _arms_only_fn := Callable()
var _sleeves := false
## The hand pose the held art closes into ([method hand_kind]), and the art it was worked out for.
var _kind: StringName = &""
var _kind_art: Resource = null
## The look the arms wear, as the native frame's number for it: 0 before the first.
var _worn := 0
## The native half ([method bind_native]); arms are only mounted when there is one.
var _follow: Object = _follower if bind_native() else null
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
## Keeps the arms on the gun's view layer ([ArmsLayer]).
var arms_layer := ArmsLayer.new()
## Keeps the arms drawable ([Fallback]).
var fallback := Fallback.new()


## Whether these arms can be drawn: gs-player-char's API, and GameSpice Sim, which moves them. Without either the view model draws its own hands.
static func available() -> bool:
	return GSAddonApi.build_level("gs_player_char") >= NEEDS_LEVEL and bind_native()


## Makes the native half (GameSpice Sim's GSSimViewFollow), which reads the tuning above by name; false without the library.
# hot-script: hook runs once a session, when the first arms are made
static func bind_native() -> bool:
	if _follower_asked:
		return _follower != null
	_follower_asked = true
	if not ClassDB.class_exists(&"GSSimViewFollow"):
		FcNativePhases.warn_off("your own arms on the weapon", "GSSimViewFollow")
		return false
	_follower = ClassDB.instantiate(&"GSSimViewFollow")
	_follower.setup(load(FcPaths.rebase("res://game/fc_view_arms.gd")), GripCurl, FcTeamBodies)  # perf-lint: allow dynamic_call once a session
	return true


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


# native-twin: GSSimViewFollow.hands
func _on_hands(anchor: Node3D, grip: Vector3, fore: Vector3, pose: StringName) -> void:
	var one := pose in ONE_HAND
	if _grip == null or _grip.anchor != anchor or _grip.is_two_hand() == one:
		_grip = GSViewGrip.one_hand(anchor, grip) if one else GSViewGrip.two_hand(anchor, grip, fore)
		arms.set_held(_grip)
	var art: Resource = body.weapons.current_art() if body != null and body.weapons != null else null
	if pose != _pose or art != _kind_art or _kind == &"":
		_pose = pose
		_kind_art = art
		_kind = hand_kind(pose, art)
	_follow.hands(self, anchor, grip, fore, pose, _kind)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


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
	# left the shotgun, minigun and marksman hands 0.06-0.28 m short of their grips (headless_viewarms).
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
		# The pump gun has a pistol grip too. Held round its stock's wrist, the glove sat on the stock with the grip bare below it.
		if (rig.hand_poses as Dictionary).has(&"shotgun"):
			(rig.hand_poses[&"shotgun"] as Dictionary)[&"firing"] = closed.duplicate()
		if (rig.hand_poses as Dictionary).has(&"launcher"):
			var tube := (rig.hand_poses[&"launcher"] as Dictionary).duplicate()
			tube[&"support"] = ((rifle.get(&"support", {}) as Dictionary)).duplicate()
			# The tube's pistol grip is held as the rifle's: the launcher pose's firing fingers stood splayed under the trigger
			# guard beside the grip (FC judge, launcher D2, lane B3).
			tube[&"firing"] = closed.duplicate()
			rig.hand_poses[LAUNCHER_TUBE] = tube
			rig.hand_poses[FOREGRIP_RIFLE] = {&"firing": closed.duplicate(),
				&"support": ((rig.hand_poses[&"launcher"] as Dictionary)[&"support"] as Dictionary).duplicate()}


## Tells [param model] the drawn size of [param rig]'s arms ([method tune]d). The hands frame scales the gun's grips about the eye to where arms of
## that size reach them (same place on screen); told the size before the shrink, it set the grips for arms 1.6 times longer.
# native-twin: GSSimViewFollow.size
static func size_model(rig: GSPlayerViewArms, model: AwViewModel, aim: float = 0.0, pose: StringName = &"") -> void:
	if _follower != null:
		_follower.size(rig, model, aim, pose)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## Real fingers (gs-player-char 27): which grip [param grip] closes into, held in [param pose] on [param art], and the
## gun's axes it closes round, from [param model]'s art grip.
# native-twin: GSSimViewFollow.fingers
static func fit_fingers(rig: GSPlayerViewArms, grip: GSViewGrip, pose: StringName, model: AwViewModel, art: Resource) -> void:
	if _follower != null:
		_follower.fingers(rig, grip, hand_kind(pose, art), model)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## The hand pose [param art] is held in: its id's in [member hand_kinds], else its art pose's ([constant POSE_KINDS]),
## else a rifle's.
# hot-script: read when the held weapon changes and the grip is set up, not per frame
static func hand_kind(pose: StringName, art: Resource) -> StringName:
	var id: StringName = art.get(&"id") if art != null else &""
	if not hand_kinds.has(id):
		id = FcModern.stand(id)
	if hand_kinds.has(id):
		return hand_kinds[id]
	return POSE_KINDS.get(pose, &"rifle")


## How many times further off than [param anchor] the weapon is drawn: the hands frame is the drawn gun (its sibling "Animated") shrunk about the eye to life size so life-size arms reach it, which put
## the arms at a third of the gun's depth, in front of all of it: no finger wrapped behind a grip and the support palm and sleeve drew over the gun. [member GSPlayerViewArms.draw_depth] draws the
## arms' depth that much further (same pixels). 1 for any other anchor.
# native-twin: GSSimViewFollow.depth
static func drawn_depth(anchor: Node3D) -> float:
	return _follower.depth(anchor) if _follower != null else 1.0  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


## The drawn weapon's box in the frame [signal AwViewModel.hands_reached] gives its points in, which the arms keep
## their elbows out of. That frame is often a bare marker (HandsFrame) with no mesh for gs-player-char to measure,
## but its points are the animated node's, so the weapon is measured there. [param boxes] keeps each weapon's own box.
# native-twin: GSSimViewFollow.bounds
static func weapon_bounds(model: AwViewModel, boxes: Dictionary) -> AABB:
	return _follower.bounds(model, boxes) if _follower != null else AABB()  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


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


## One dress per body for the live view and the kill view alike: sleeves on all but a [member team_bare_forearms] body, its [method glove_for] colour.
## The live view gave a team body's gloves only on a team and the kill view by body, so an FFA hand changed from olive to brown between them (FC
## shotgun judge, glove flicker).
static func glove_for(body_id: StringName) -> Color:
	return team_gloves.get(body_id, GLOVE_COYOTE)


## The first-person sleeve colour of [param body_id]: its [member body_sleeves] one, below [constant BODY_SLEEVES_LEVEL]
## [constant SLEEVE_TAN] on a [member tan_bodies] body, else [constant SLEEVE_DRAB].
static func sleeve_for(body_id: StringName) -> Color:
	if GSAddonApi.build_level("gs_player_char") >= BODY_SLEEVES_LEVEL:
		return body_sleeves[body_id][0] if body_sleeves.has(body_id) else SLEEVE_DRAB
	return SLEEVE_TAN if tan_bodies.get(body_id, false) else SLEEVE_DRAB


## Names [param sleeve]'s camouflage tones to gs-player-char once: the live arms are dressed every frame, and naming them drops its sleeve materials.
static func _name_camo(sleeve: Color, light: Color, brown: Color, dark: Color) -> void:
	var tones := Basis(Vector3(light.r, light.g, light.b), Vector3(brown.r, brown.g, brown.b), Vector3(dark.r, dark.g, dark.b))
	if _camo_named.get(sleeve) == tones:
		return
	_camo_named[sleeve] = tones
	(GSViewArmsMaterial as Object).call(&"set_sleeve_camo", sleeve, light, brown, dark)  # perf-lint: allow dynamic_call gs-player-char 100 API, once per sleeve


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
		_name_camo(tones[0], tones[1], tones[2], tones[3])
	elif level >= CAMO_LEVEL and tan_bodies.get(body_id, false):
		_name_camo(SLEEVE_TAN, CAMO_TAN[0], CAMO_TAN[1], CAMO_TAN[2])
	elif level >= CAMO_LEVEL:
		_name_camo(SLEEVE_DRAB, CAMO_DRAB[0], CAMO_DRAB[1], CAMO_DRAB[2])
	# Bare forearms end in the wearer's own skin (no tan glove against an orange arm: FC judge, glove/skin mismatch).
	rig.glove_colour = Color(0, 0, 0, 0) if bare else glove_for(body_id)


## Holding, follows the whole look like the drawn weapon, so pitch never takes the grip out of reach; empty-handed
## (a downed crawl), by yaw only. Hidden with the view model or a scope. All of it is the native frame's, which answers the
## ground speed: NAN with no camera to follow, below 0 while dead.
# native-twin: GSSimViewFollow.frame
func _process(delta: float) -> void:
	var speed: float = _follow.frame(self)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	if is_nan(speed):
		return
	var model: AwViewModel = body.weapons.view_model() if body.weapons != null else null
	arms_layer.follow(arms, model)
	if not fallback.tick(arms, model, body.camera, _depth if draw_at_gun_depth and holding() else 1.0):
		set_process(false)
		return
	# Not while dead: a tick counts as a drawn frame, so the next life's first grip would be eased in from the dead hand's pose.
	if speed < 0.0:
		return
	arms.tick(speed, delta)
	GloveCuff.follow(arms)


## The native frame calls this when the arms' look may have changed ([member _worn]): the cvar's look, else the team body's,
## else the player's own.
# hot-script: hook the native frame calls it on a change of look only
func _wear_look() -> void:
	var over := arm_set_look(rules, _arm_set)
	var team := team_look(body, _team_set) if over == null else null
	# Only a team body's arms are drawn, so no collar or chest rises into the bottom of the view as the clip breathes.
	# Set before the override, which rebuilds the mesh with it.
	arms.hide_vertex_fn = _arms_only_fn if team != null else _no_hide_fn
	# Dressed by the body drawn: a team body's id, else the override's or the player's own (an FFA look's gloves too).
	var drawn: GSHumanoidLook = over if over != null else arms.own_look
	_dress(_team_set[2] if team != null else (drawn.body if drawn != null else &""))
	arms.set_look_override(over if over != null else team)


## The per-frame fit of [param rig] to the weapon [param model] holds, for the live view and the kill view alike: the hands frame's size and aim, the
## arms' drawn depth at the gun's ([param depth], [method drawn_depth]), the art's hand and forearm sizes and lean ([param own_lean] when the art has
## none).
# native-twin: GSSimViewFollow.fit
static func follow_model(rig: GSPlayerViewArms, model: AwViewModel, depth: float, pose: StringName, own_lean: float,
		has_min_depth: bool, has_draw_depth: bool) -> void:
	if bind_native():
		_follower.fit(rig, model, depth, pose, own_lean, has_min_depth, has_draw_depth)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed


func holding() -> bool:
	return arms != null and arms.shown and _grip != null and _grip.is_valid()


