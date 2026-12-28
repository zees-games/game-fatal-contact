extends GSConfig

## Fatal Contact's server tunables for [GSGameConfigBinder]: `fc_<field>` cvars, a `config` profile at
## `cfg/server/game/game-fatal-contact/config/game.yml`, `ARENA_*` env and `--arena-*` argv.

## `@export_group` -> the cfg file it lives in: `cfg/game/game-fatal-contact/config_<file>/game.yml`.
const FcContent := preload("fc_content.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcModes := preload("fc_modes.gd")
const CFG_FILES := {
	"Horde": "horde", "Players": "players", "Kill rewards": "players", "Stomp": "players", "Match": "match", "Bots": "match", "Awards": "awards", "Surf": "surf", "Simulation": "match",
}


## The binder every entry point uses: [param config] layered, one cfg file per [constant CFG_FILES] entry.
static func make_binder(config: GSConfig, json_path := "") -> GSGameConfigBinder:
	var b := GSGameConfigBinder.create(config, "game-fatal-contact", "fc", json_path)
	b.grouped = true
	b.group_files = CFG_FILES
	return b


func env_prefix() -> String:
	return "ARENA_"


func cli_prefix() -> String:
	return "--arena-"


@export_group("Horde")
## Horde monsters per player at the most intense moment.
@export_range(0.0, 40.0, 0.5) var horde_peak_per_player: float = 8.0

## Horde monsters per player while the pressure builds.
@export_range(0.0, 40.0, 0.5) var horde_build_up_per_player: float = 3.5

## Horde monsters per player in a lull.
@export_range(0.0, 40.0, 0.5) var horde_relax_per_player: float = 1.0

## Most horde monsters alive at once, whatever the player count.
@export_range(1, 200, 1) var horde_cap: int = 36

## Nearest metres from a player the horde spawns a monster.
@export_range(1.0, 100.0, 1.0) var horde_spawn_min_distance: float = 12.0

## Farthest metres from a player the horde spawns a monster.
@export_range(2.0, 200.0, 1.0) var horde_spawn_max_distance: float = 34.0

## Monsters spawned per burst.
@export_range(1, 20, 1) var horde_spawn_burst: int = 3

## Seconds between spawn bursts.
@export_range(0.1, 30.0, 0.1) var horde_spawn_interval: float = 0.6


func validate() -> GSResult:
	if FcModes.by_id(StringName(default_mode)) == null:
		return GSResult.fail(GSError.CODE_INVALID, "default_mode: no mode '%s'" % default_mode)
	if FcMap.by_id(StringName(default_map)) == null:
		return GSResult.fail(GSError.CODE_INVALID, "default_map: no built-in map '%s'" % default_map)
	if horde_spawn_max_distance <= horde_spawn_min_distance:
		return GSResult.fail(GSError.CODE_INVALID, "horde_spawn_max_distance must exceed horde_spawn_min_distance")
	if max_health_cap > 0.0 and max_health_cap < player_health:
		return GSResult.fail(GSError.CODE_INVALID, "max_health_cap must be 0 (unlimited) or at least player_health")
	return GSResult.success(null)


@export_group("Players")
## Health a player spawns with and heals up to.
@export_range(1.0, 1000.0, 1.0) var player_health: float = 100.0

## Armour a player can carry.
@export_range(0.0, 1000.0, 1.0) var player_armour: float = 100.0

## Health regained per second; 0 keeps health a pickup.
@export_range(0.0, 100.0, 0.5) var player_regen: float = 0.0

## How far under an imported map's bounds a player is counted as out of it, metres.
@export_range(1.0, 200.0, 1.0) var fall_out_depth: float = 10.0

## Standing height of every avatar and its collision hull, in map units (the classic shooter's player is 72). The visible figure is scaled to it, so all avatars stand the same; the eye is 8 units (half the radius) under the top, 64.
@export_range(16.0, 400.0, 1.0) var avatar_height_units: float = 72.0

## Crouched height in map units: the crouched hull, the crouched eye (8 under it) and the height the hit zones squeeze to, so all three agree. 54, three quarters of standing as in the later classic shooters, is where the drawn figure crouches with its knees near square; the original's 36 squeezed the zones under the drawn head.
@export_range(8.0, 400.0, 1.0) var avatar_crouch_units: float = 54.0

## How far above the crouched hull the hit zones squeeze to, in map units (0 = with the hull): gs-player-char's crouch walk draws the head 2 cm clear of a zone squeezed to 54 units. Only the zones; the hull and the eye keep avatar_crouch_units.
@export_range(0.0, 100.0, 0.5) var avatar_crouch_zone_lift_units: float = 4.0

## Half the hull's width in map units (16, a 32 wide hull).
@export_range(2.0, 100.0, 0.5) var avatar_radius_units: float = 16.0

## Metres in a map unit. 0.01905 is the scale imported maps are drawn at, so a 72 unit player is 1.37 m beside a 2.13 m door; 0.0254 makes the player 1.83 m but 96 map units tall.
@export_range(0.005, 0.1, 0.00005) var avatar_unit_metres: float = 0.01905

## How much wider and deeper than its natural proportions the drawn figure is, so its trunk fills the hull (1.2: the 72 unit body is 1.37 m, and the stock 1.8 m proportions drawn that small left the trunk about half the hull). 1 draws the body as modelled. Needs gs_player_char level 92; older addons ignore it.
@export_range(0.5, 2.0, 0.01) var avatar_girth: float = 1.2

## The addon's upper body shaping on the drawn figure (hip twist, roll and sway, strafe lean, head on the aim, steady chest, follow-through, per-figure variation). Off (the default) keeps the drawn shoulders inside the hit zones; on, some figures carry one out of them.
@export var avatar_body_shaping: bool = false

## Team avatars: the body each side wears in a team mode, in team order (comma list; an empty entry leaves that side its own looks). Each is <id>.glb (web builds: <id>.webp.glb first) in team_body_dirs; a missing one falls back to the player's own look. The server's fc_team_avatars turns them on or off.
@export var team_bodies: String = "fc_swat,fc_military"

## Free-for-all avatars: 1 (default) deals every player one of the team_bodies (the operators) by player id, alternating, in their own colours, unless the player's own look is a choice; 0 draws the library people. The same operators are what a team mode puts on the sides; emptying team_bodies removes them everywhere, the server's fc_team_avatars 0 removes them for every client of that server.
@export_range(0, 1, 1) var ffa_bodies: int = 1

## Directories searched in order for the team bodies' <id>.glb (comma list). The files are not in this repository: content.lock.json pins them from the fc-player-classes pack into res://assets/team_bodies.
@export var team_body_dirs: String = "user://team_bodies,res://assets/team_bodies"

@export_group("Kill rewards")
## Health a headshot kill gives its killer (default 5). 0 gives none.
@export_range(0.0, 1000.0, 1.0) var headshot_heal: float = 5.0

## Most health a headshot's reward may lift a player to; a player spawns on [member player_health]. 0 is unlimited. Other healing still stops at [member player_health].
@export_range(0.0, 10000.0, 1.0) var max_health_cap: float = 110.0

## Health every kill gives its killer, on top of a headshot's (default off).
@export_range(0.0, 1000.0, 1.0) var kill_reward_heal: float = 0.0

## Armour every kill gives its killer (default off).
@export_range(0.0, 1000.0, 1.0) var kill_reward_armour: float = 0.0

## Every kill gives its killer haste (a speed boost for a while; default off).
@export var kill_reward_haste: bool = false

## Every kill gives its killer empowered (more damage for a while; default off).
@export var kill_reward_empowered: bool = false

@export_group("Stomp")
## Landing on a player's head hurts them.
@export var stomp_enabled: bool = true

## Health a stomp takes; 0 kills outright.
@export_range(0.0, 1000.0, 1.0) var stomp_damage: float = 0.0

## Downward speed in m/s needed for a stomp.
@export_range(0.0, 100.0, 0.5) var stomp_min_speed: float = 4.0

## Metres the feet may be above or below the top of the head.
@export_range(0.0, 2.0, 0.05) var stomp_head_tolerance: float = 0.35

## Whether teammates can be stomped (ignores friendly fire).
@export var stomp_same_team: bool = false

## Upward speed in m/s the stomper bounces with.
@export_range(0.0, 50.0, 0.5) var stomp_bounce: float = 8.0

## Seconds before the same player can stomp again.
@export_range(0.0, 30.0, 0.1) var stomp_cooldown_sec: float = 0.5

## Sound id played on a stomp (a gs-audio id).
@export var stomp_sound: String = "stomp"

## Effect id spawned on a stomp (a gs-fx id).
@export var stomp_effect: String = "stomp_puff"

@export_group("Match")
## Respawn delay in seconds: 0 is at once after the death view (Space skips it), -1 keeps the mode's.
@export_range(-1.0, 60.0, 0.5) var respawn_delay_sec: float = 0.0

## Seconds of protection after a spawn (0.5 works); -1 keeps each mode's own. Default 3.
@export_range(-1.0, 60.0, 0.1) var spawn_protection_sec: float = 3.0

## What ends spawn protection early: 0 nothing (it runs its seconds out), 1 the first shot (default: a player
## cannot clear a room while invulnerable), 2 the first move or jump, 3 either. Ends all three records at once.
@export_range(0, 3, 1) var spawn_protection_break: int = 1

## Feet of travel from the spawn point, in any direction, that end spawn protection. Default 2; 0 turns
## the distance check off. Independent of [member spawn_protection_break].
@export_range(0.0, 100.0, 0.5) var spawn_protection_move_feet: float = 2.0

## Whether a protected player is drawn inside a translucent bubble (everyone else sees it; you do not see
## your own). Default on.
@export var spawn_protection_bubble: bool = true

## Friendly fire: -1 keeps each mode's own, 0 off, 1 on.
@export_range(-1, 1, 1) var friendly_fire: int = -1

## The mode a solo game and a server play when nothing names one (`--mode`, `fc_mode`).
@export var default_mode: String = "tdm"

## The built-in map a solo game and a server start on when nothing names one (`--map`, the site's "Play map").
@export var default_map: String = "dm_atrium"

@export_group("Awards")
## Points a kill is worth before its medals.
@export_range(0, 1000, 1) var award_kill_points: int = 100

## Kills by one player this close together (seconds) chain into a double, a triple, a multi kill.
@export_range(0.5, 30.0, 0.5) var award_multi_window_sec: float = 4.0

## Ending a streak at least this long is a shutdown.
@export_range(2, 50, 1) var award_shutdown_at: int = 5

## Kills closer than this (metres) are point blank.
@export_range(0.5, 50.0, 0.5) var award_point_blank_m: float = 3.0

## Kills from at least this far (metres) are long shots.
@export_range(5.0, 500.0, 1.0) var award_long_shot_m: float = 30.0

## Kills of one victim without being killed back that make you their nemesis.
@export_range(2, 20, 1) var award_nemesis_at: int = 3

@export_group("Bots")
## Players a server fills to with bots when nothing else sets bot_quota.
@export_range(0, 1, 1, "or_greater") var bot_quota: int = 6

## Bot path searches a tick has room for: over it a bot walks on as it was and asks again next think. 0 is no limit.
@export_range(0, 1, 1, "or_greater") var bot_path_searches: int = 16

## Bots a solo game starts with when `--bots` gives none. 0 is an empty arena.
@export_range(0, 1, 1, "or_greater") var solo_bots: int = 5

@export_group("Surf")
## Whether surfing plays a quiet glide.
@export var surf_sounds: bool = true

## Surf glide level: 0 off, 1 stock level.
@export_range(0.0, 2.0, 0.05) var surf_volume: float = 0.6

## Speed in m/s under which the surf glide is silent.
@export_range(0.0, 60.0, 0.5) var surf_quiet_speed: float = 4.0

## Speed in m/s at which the surf glide is loudest and highest.
@export_range(1.0, 200.0, 0.5) var surf_full_speed: float = 22.0

## Surf glide pitch at the quiet speed.
@export_range(0.25, 2.0, 0.01) var surf_pitch_low: float = 0.75

## Surf glide pitch at the full speed.
@export_range(0.25, 3.0, 0.01) var surf_pitch_high: float = 1.35

## Whether footsteps and landings stop while surfing.
@export var surf_mute_steps: bool = true


@export_group("Simulation")
## Ticks a second for solo and a listen host (project.godot's physics rate is the same default); a dedicated server runs the host's sv_tickrate instead. Above 66 costs CPU in proportion; not yet measured with 32 bots.
@export_range(20, 128, 1) var tick_rate: int = FcContent.TICK_RATE

## Solo on its own server process (FcSimHost): the tick rate by player count (bots and you) in gs-server's `sv_tickrate_tiers` grammar (GSTickTiers), read as the solo server starts and again while it runs: a bot or player count that moves into another tier, or ticks dearer than their length for sv_retier_over_sec, re-tiers it (FcTickRetier; sv_retier, sv_retier_min_sec; 0 turns each off); it overrides [member tick_rate]. A tick dearer than its length cannot keep real time, and then the whole game, gravity included, runs slower than the clock: on PH 64 players cost about 32 ms a tick and held 20-30 ticks a second of 66. Empty keeps [member tick_rate] at every count.
@export var solo_tick_tiers: String = "players<=33:66,<=65:33,else:22"

## Solo on its own server process: seconds between repeats of the in-game "server behind" line while the server stays under its tick rate. It is said as the server falls behind and again after it caught up; 0 says it on every 5 s report that is behind.
@export_range(0.0, 3600.0, 1.0, "or_greater") var behind_notice_sec: float = 300.0

## Opens the in-game "server behind" line; the client keeps lines that begin with it in the chat box and off the centre notice.
const BEHIND_PREFIX := "The server cannot keep up"

## [member default_map], or the stock one when it names no built-in map (a lenient solo load keeps a typo).
func start_map() -> FcMap:
	var map: FcMap = FcMap.by_id(StringName(default_map))
	return map if map != null else FcMap.by_id(FcModes.DEFAULT_MAP_ID)


## The surf fields as [method GSAudioSurfRules.apply_values] takes them.
func surf_values() -> Dictionary:
	return {
		"sounds": surf_sounds, "volume": surf_volume, "quiet_speed": surf_quiet_speed,
		"full_speed": surf_full_speed, "pitch_low": surf_pitch_low, "pitch_high": surf_pitch_high,
		"mute_steps": surf_mute_steps,
	}
