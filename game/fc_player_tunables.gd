extends RefCounted
## Fatal Contact's movement tunables, held apart from the player so that file stays readable.

## [b]The body is the classic shooter's, in the map's own units.[/b] A player is 72 units tall
## (crouched 54) and 32 wide, the eye 64 units up (46 crouched); a unit is `avatar_unit_metres` (0.01905, the scale
## every imported map is drawn at), so a person is 1.37 m beside a 2.13 m door, as in the original.
## At 1.83 m (what 0.0254 m a unit would make) the same person stood 96 map units tall. The controller
## puts the eye at the height less half the radius, which is 64 units for a 72 unit, 16 unit radius body.
## [member GSHumanoidFigure] scales whatever body it is given to the standing height, so every avatar
## follows. `FcGame` writes these from `FcConfig` through [method configure_body] (cvars `fc_avatar_*`).
static var avatar_height_units: float = 72.0
static var avatar_crouch_units: float = 54.0
static var avatar_radius_units: float = 16.0
static var avatar_unit_metres: float = 0.01905
## How far above the crouched hull the hit zones squeeze to, in map units (`avatar_crouch_zone_lift_units`; 0 = with the hull). gs-player-char's
## crouch walk rides its hips 0.21 over the idle crouch (CROUCH_WALK_RISE, so it is no knees-out frog squat, #22475): the drawn crouched head (pitched
## ~25 degrees) stands 2 cm clear of a zone squeezed to the 54 unit hull, and a shot at the middle of it missed (headless_figure_fit HeadMid).
static var avatar_crouch_zone_lift_units: float = 4.0
## Width and depth of the drawn figure relative to its natural build (`avatar_girth`); the hull is unchanged.
static var avatar_girth: float = 1.0
## Whether the drawn figure gets the addon's upper body shaping (`avatar_body_shaping`).
static var avatar_body_shaping: bool = true
const FcTeamBodies := preload("fc_team_bodies.gd")
## The first GameSpice Sim level that keeps the shoulders in the hit zones under a pelvis sway; an older one draws no shaping.
const SHAPING_LEVEL := 233
## The addon's shaping members; 0 turns each off.
const BODY_SHAPING: Array[StringName] = [
	&"hip_twist_deg", &"hip_roll_deg", &"hip_sway_m", &"strafe_hip_deg", &"strafe_lean_deg",
	&"head_aim", &"chest_steady", &"overlap", &"variation", &"arm_swing_deg", &"elbow_swing",
]


## How a body starts, stops and changes gait (GSHumanoidFigure): a running start skips the walk, a stop from a sprint does not flash the run, and a sprint key held at a walk is no sprint.
## Net start acceleration here is about 14 m/s2 walking, 25 running and 52 sprinting; a stop brakes at 16 to 31.
const GAIT := {&"start_run_accel": 20.0, &"brake_accel": 6.0, &"sprint_min_speed": 3.2}


## Builds a figure's body, sets [constant GAIT] and applies the body shaping setting to its upper body motion (an older addon has none). `figure` is a GSHumanoidFigure.
static func build_figure(figure: Variant, look: Variant, height: float) -> void:
	figure.build(look, height)
	for key: StringName in GAIT:
		figure.set(key, GAIT[key])  # perf-lint: allow dynamic_call once per body built; an older addon has none
	if FcTeamBodies.SLING_BACKS.has(look.body):
		figure.set(&"sling_back", FcTeamBodies.SLING_BACKS[look.body])  # perf-lint: allow dynamic_call once per body built; no such property before gs-player-char 195
	var secondary: Variant = figure.get(&"secondary")  # perf-lint: allow dynamic_call once per body built
	if secondary != null and not (avatar_body_shaping and GSAddonApi.build_level("gs_sim") >= SHAPING_LEVEL):
		for member in BODY_SHAPING:
			(secondary as Object).set(member, 0.0)  # perf-lint: allow dynamic_call once per body built


## The height Fatal Contact's hit zones, view and fallbacks were drawn for, metres.
const LEGACY_HEIGHT := 1.8

## Ground speeds, m/s. The run (no key held) is a quiet jog; Shift sprints at 5.74, the run before 2026-12-27.
const RUN_SPEED := 3.5
const SPRINT_SPEED := 5.74
## The slow walk, crouch walk and aimed speed: what they were at the 5.74 run.
const SLOW_SPEED := 2.583
## Sprint speed as a fraction of the run (`fc_sprint_scale`).
const SPRINT_SCALE := SPRINT_SPEED / RUN_SPEED

## The movement command's aim bit and the share of ground speed an aimed player keeps (sv_ads_speed_mult).
const AIM_BUTTON := GSFpsCommand.BUTTON_USER_1
const AIM_SPEED_SCALE := SLOW_SPEED / RUN_SPEED


static func configure_body(height_units: float, crouch_units: float, radius_units: float, unit_metres: float) -> void:
	avatar_height_units = maxf(height_units, 8.0)
	avatar_radius_units = clampf(radius_units, 2.0, avatar_height_units * 0.5)
	# A crouch cannot be shorter than the capsule is wide, nor taller than standing.
	avatar_crouch_units = clampf(crouch_units, avatar_radius_units * 2.0, avatar_height_units)
	avatar_unit_metres = clampf(unit_metres, 0.005, 0.1)


static func stand_height_m() -> float:
	return avatar_height_units * avatar_unit_metres


static func crouch_height_m() -> float:
	return avatar_crouch_units * avatar_unit_metres


static func radius_m() -> float:
	return avatar_radius_units * avatar_unit_metres


## The share of standing height the hit zones squeeze to fully crouched: the crouched hull's, lifted by
## [member avatar_crouch_zone_lift_units], never over standing. [param stand] and [param crouch] are the controller's
## tunables (metres), so a player built on other numbers still squeezes with its own hull.
static func crouch_zone_ratio(stand: float, crouch: float) -> float:
	return clampf((crouch + maxf(avatar_crouch_zone_lift_units, 0.0) * avatar_unit_metres) / maxf(stand, 0.01), 0.0, 1.0)


## Standing eye height above the feet, metres: what [GSFpsMotor] reports (height less half the radius).
static func eye_height_m() -> float:
	return stand_height_m() - radius_m() * 0.5


## Hit zones, bounds and fallbacks drawn for 1.8 m, multiplied by this.
static func body_scale() -> float:
	return stand_height_m() / LEGACY_HEIGHT


static func apply_body(tunables: GSFpsTunables) -> void:
	tunables.stand_height = stand_height_m()
	tunables.crouch_height = crouch_height_m()
	tunables.radius = radius_m()


# hot-script: rules the movement profile, built once for each player
static func make() -> GSFpsTunables:
	var tunables := GSFpsTunables.with_profile("classic")
	apply_body(tunables)
	tunables.walk_speed_scale = SLOW_SPEED / RUN_SPEED
	tunables.max_velocity = 400.0
	tunables.max_wish_speed = 0.0
	tunables.step_height = 0.4
	tunables.max_speed = RUN_SPEED
	tunables.accelerate = 12.0
	tunables.friction = 5.5
	tunables.stop_speed = 3.0
	# High air acceleration with a low wish-speed cap is the classic formula: it does
	# nothing when you hold forward and everything when you turn while strafing.
	tunables.air_accelerate = 140.0
	tunables.max_air_wish_speed = 1.2
	tunables.gravity = 22.0
	tunables.jump_height = 1.25
	# Off by default: holding jump does not bunny hop, each hop needs a fresh press. fc_auto_hop 1 turns it on (a mode or an operator's choice).
	tunables.auto_hop = false
	tunables.coyote_time = 0.08
	tunables.jump_buffer_time = 0.12
	# Shift sprints: unlimited (no stamina) and fireable. With fc_dash 1 the same bit also dashes.
	tunables.sprint_speed_scale = SPRINT_SCALE
	tunables.crouch_speed_scale = SLOW_SPEED / RUN_SPEED
	# Crouch at a run slides (GSFpsSlidePreset.apply_run: a burst and a long, low-friction carry).
	GSFpsSlidePreset.apply_run(tunables)
	# Source's floor rule: a face with a normal under 0.7 up (steeper than 45.57 degrees) is no floor. At the addon's 46 the surf ramps between the two were walked on.
	tunables.max_slope_angle = rad_to_deg(acos(0.7))
	# Only a sprint slides.
	tunables.slide_requires_sprint = true
	# E throws you upward on a cooldown, on the command's first user bit (the weapon buttons
	# ride in their own). Off by default: a stray E must not fire the player; fc_launch 1 enables it.
	tunables.launch_enabled = false
	tunables.launch_button = GSFpsCommand.BUTTON_USER_0
	tunables.launch_velocity = 15.5
	tunables.launch_cooldown = 8.0
	# Down the sights the motor slows the player, the same in prediction and on the server.
	tunables.aim_button = AIM_BUTTON
	tunables.aim_speed_scale = AIM_SPEED_SCALE
	# Shift dashes when this is on (it shares the sprint bit). A press throws you along the way you steer.
	# Off by default: fc_dash 1 turns it on (a mode or an operator's choice).
	tunables.dash_enabled = false
	tunables.dash_button = GSFpsCommand.BUTTON_SPRINT
	tunables.dash_speed = 15.0
	tunables.dash_lift = 2.5
	tunables.dash_cooldown = 3.0
	# Walls: run a few steps along one, jump off it, ride it down. gs-player-controller's defaults for everything but these four (docs/wall-movement.md there, docs/modes.md here).
	# The run needs MORE than the 3.5 m/s plain run along the wall, so a run is something a player does on purpose (a sprint will do): at the run speed or under, every jump beside a wall would become a run and peak about 40% lower than meant.
	# The wall jump needs no speed at all, and the slide catches a fall against a wall.
	tunables.wall_run_enabled = true
	# Sprint held, in air a jump began: walking or running off a slope or stair beside a wall starts no run.
	tunables.wall_run_requires_sprint = true
	tunables.wall_run_min_speed = 4.5
	# Touching a wall in the air starts a run (the heading turns along it); a press jumps off.
	tunables.wall_run_auto = true
	tunables.wall_run_on_jump = false
	# Off: auto runs start on every in-air touch and a view turn on each snapped the camera (fc-native-via-gs-app-1). fc_wall_run_turn_view 1 opts in.
	tunables.wall_run_turn_view = false
	tunables.wall_run_turn_view_max_angle = 90.0
	tunables.wall_run_cooldown = 0.4
	tunables.wall_jump_enabled = true
	tunables.wall_slide_speed = 2.5
	return tunables


## The movement keys a server owner may change on a running server (`fc_slide*`,
## `fc_launch*`), and that RULES carries to every client so prediction agrees.
const MOVEMENT_RULES: PackedStringArray = [
	"speed_scale", "max_speed", "walk_speed_scale", "sprint_speed_scale", "crouch_speed_scale", "aim_speed_scale",
	"slide_enabled", "slide_min_speed", "slide_boost", "slide_max_speed",
	"slide_friction", "slide_duration", "slide_cooldown", "slide_requires_sprint",
	"auto_hop",
	"launch_enabled", "launch_velocity", "launch_forward", "launch_cooldown",
	"dash_enabled", "dash_speed", "dash_lift", "dash_cooldown",
	"wall_run_enabled", "wall_run_requires_sprint", "wall_run_min_speed", "wall_run_max_time", "wall_run_gravity_scale",
	"wall_jump_enabled", "wall_jump_push_speed", "wall_jump_up_speed", "wall_jump_max_per_air",
	"wall_slide_speed",
	"wall_run_end_speed", "wall_run_vertical_damping", "wall_run_max_fall_speed",
	"wall_run_max_approach_angle", "wall_jump_look_blend", "wall_jump_max_per_wall",
	"wall_run_body_roll", "wall_run_body_yaw",
	"wall_run_auto", "wall_run_on_jump", "wall_run_turn_view", "wall_run_turn_view_max_angle", "wall_run_jump_min_speed", "wall_run_jump_max_angle", "wall_run_cooldown",
	"wall_run_min_height", "wall_run_min_length",
	"wall_max_angle_from_vertical",
]

## The rules in [constant MOVEMENT_RULES] that pose a drawn body rather than move one: they
## are not tunables, they live on [member body_motion], and these are their defaults.
const BODY_RULES := {"wall_run_body_roll": 25.0, "wall_run_body_yaw": 12.0}


## Tunables a class (or a per-server profile entry) may override through its `attributes`
## dictionary, keyed by the tunable's own name; the typed class fields live in gs-player-class.
const CLASS_ATTRIBUTES: PackedStringArray = ["wall_run_min_height", "wall_run_min_length"]


## Writes the [constant CLASS_ATTRIBUTES] a class sets onto [param tunables]; one it leaves out
## keeps the server's value, so a cvar is never undone by a respawn.
static func apply_class_attributes(def: Object, tunables: Object) -> int:
	var attrs: Variant = def.get("attributes") if def != null else null
	var written := 0
	for key: String in CLASS_ATTRIBUTES:
		if attrs is Dictionary and (attrs as Dictionary).has(key):
			tunables.set(key, float((attrs as Dictionary)[key]))
			written += 1
	return written


## What a combat surf map plays with, as overrides on [method fc_tunables].
##
## [b]The genre's air control, because the map was built for it.[/b] A surf ramp is ridden
## by strafing into it in the air, and how far that turns a player is `air_accelerate`
## against a wish speed capped at `max_air_wish_speed`: Fatal Contact's own pair (140 against
## a 1.2 m/s cap) is a floaty deathmatch, and on a ramp it is a player who cannot hold the
## line the mapper drew. The numbers are the genre's, converted at 0.01905 m a unit:
## `sv_airaccelerate 150` (what game-airdrift runs these maps at, and `fc_surf_airaccelerate`
## changes it), a 30 u/s wish cap, 800 u/s² of gravity, a 57-unit jump and the 3500 u/s
## speed limit. Gravity and the jump travel together because the gaps between ramps were
## sized for that arc — at Fatal Contact's 22 m/s² a jump off a ramp lands 30% short.
##
## The ground is left alone: running speed, friction, slide, launch and dash are the
## Fatal Contact's on every map, because the fights between the ramps are Fatal Contact fight.
const SURF_TUNABLES := {
	"air_accelerate": 150.0,
	"max_air_wish_speed": 30.0 * 0.01905,
	"gravity": 800.0 * 0.01905,
	"jump_height": 57.0 * 0.01905,
	"max_velocity": 3500.0 * 0.01905,
}

