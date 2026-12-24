extends RefCounted

## The switches of the server's small per-tick loops that GameSpice Sim can own. Each class falls back to its script when its
## switch is off or the library lacks the class.

## The counts of `fc_shot_stats.gd` and the class of a miss; read at a match's start and at a reset.
static var shot_stats := true
## Movement scales are written when an effect, a carrier or a player's tunables change, not looked for on every player each tick.
static var effect_events := true
## Counts the writes of any player's tunables: `fc_effects.gd` scales everybody again when it moved.
static var speed_writes := 0

## Ticks between two looks at every spectator's target when no death, spawn or departure asks for one; 0 looks every tick.
static var spectate_recheck := 16

## The players near a pickup come from their native rows, so the drops look at nobody else.
static var roster_takers := true

## The players near a hurt volume, a resupply locker or the jail's button come from their native rows (`fc_player_zones.gd`).
static var player_zones := true

## The nearest goal of each player and their playtime come from a native table (`fc_goal_table.gd`).
static var progress_goals := true

## The rewind history is recorded off the players' native rows, not gathered player by player (`fc_game_unlag.gd`).
static var unlag_rows := true

## Who fell fast enough to stomp, and who stands under them, come from their native rows (`fc_game_unlag.gd`).
static var stomps := true

## Only the players near a capture area or a flag are shown to gs-objective (`fc_presence_near.gd`).
static var presence := true

## GameSpice Sim runs the objectives' tick, with the living read off GSSimWorld's rows (`fc_objective_feed.gd`): 0 never; 1
## gs-objective's native tick where people are counted in an area, and for the flags one call for a tick in which none changes
## hands; 2 gs-objective's native tick for the flags too, slower than the script. The flags on dm_box at 32 players (staging,
## headless), p50 at 0 / 1 / 2: 31 / 10 / 50 us all home, 48 / 14 / 74 one carried, 30 / 14 / 50 one lying; so 1.
static var objectives := 1

## Only the players near a thrown knife lying still are asked to take it (`fc_knife_near.gd`).
static var knives := true

## Only the players near a loose toy are pushed against it (`fc_toy_near.gd`).
static var toys := true

## Only the players near a fire or a utility grenade's blast are measured against it (`fc_grenades.gd`).
static var grenades := true

## The living players the horde reads three times a tick come from their native rows (`fc_horde_rows.gd`).
static var horde := true

## Only the players whose round-freeze hold must change are named, from their native rows (`fc_game_input.gd`).
static var round_freeze := true

## Which map weapon points refill this tick comes from GameSpice Sim's deadlines (`fc_weapon_spawns.gd`).
static var spawn_waits := true

## The gs-player-controller level that marks a motor row stale whenever script writes the state it mirrors.
const _MARKS_LEVEL := 72
## 1 when it does, 0 when it is older, -1 before the first ask.
static var _marks := -1
static var _areas := false

## GameSpice Stats' summing class, by path: the pinned addon may be older than it.
const _STAT_TALLY := "res://addons/gs_stats/runtime/gs_stats_tally.gd"
## GS-objective's native tick and GS-map's volume step, by path for the same reason.
const _OBJECTIVE_NATIVE := "res://addons/gs_objective/runtime/gs_objective_native.gd"
const _MAP_VOLUMES := "res://addons/gs_map/io/gs_map_volumes.gd"


static func bind_cvars(add_cvar: Callable) -> void:
	_bind(add_cvar, "sv_native_shot_stats", shot_stats, "GameSpice Sim counts the shots and classes the misses, from the next match", _set_shot_stats)
	_bind(add_cvar, "sv_effect_events", effect_events, "effect speeds are written when something changed them", _set_effect_events)
	_bind(add_cvar, "sv_spectate_events", spectate_recheck > 0, "a spectator's target is looked at when somebody dies, spawns or leaves, and four times a second", _set_spectate_events)
	_bind(add_cvar, "sv_native_stat_tally", true, "GameSpice Sim sums the stat readings, from the next map", _set_stat_tally)
	_bind(add_cvar, "sv_native_drop_takers", roster_takers, "GameSpice Sim names the players near a pickup from their own rows", _set_roster_takers)
	_bind(add_cvar, "sv_native_zones", player_zones, "GameSpice Sim names the players near a hurt volume, a resupply locker or the jail's button", _set_player_zones)
	_bind(add_cvar, "sv_native_progress", progress_goals, "GameSpice Sim holds each player's goals and playtime", _set_progress_goals)
	_bind(add_cvar, "sv_native_unlag_rows", unlag_rows, "GameSpice Sim records the rewind history off the players' own rows", _set_unlag_rows)
	_bind(add_cvar, "sv_native_stomps", stomps, "GameSpice Sim names who fell fast enough to stomp and who is under them", _set_stomps)
	_bind(add_cvar, "sv_native_presence", presence, "GameSpice Sim names the players near a capture area or a flag", _set_presence)
	add_cvar.call("sv_native_objectives", str(objectives),
		"1: GameSpice Sim runs the hill's, the control points' and the flags' tick, with the living read off GSSimWorld's rows; 2: the flags' through gs-objective's native tick (slower than the script's); 0: the script's loops.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(2.0).changed.connect(_set_objectives)
	_bind(add_cvar, "sv_native_knives", knives, "GameSpice Sim names the players near a thrown knife lying still", _set_knives)
	_bind(add_cvar, "sv_native_toys", toys, "GameSpice Sim names the players near a loose toy", _set_toys)
	_bind(add_cvar, "sv_native_grenades", grenades, "GameSpice Sim names the players near a fire or a utility grenade", _set_grenades)
	_bind(add_cvar, "sv_native_horde", horde, "GameSpice Sim tells the horde who lives, where and how loud", _set_horde)
	_bind(add_cvar, "sv_native_round_freeze", round_freeze, "GameSpice Sim names whom the round freeze must hold or let go", _set_round_freeze)
	_bind(add_cvar, "sv_native_spawn_waits", spawn_waits, "GameSpice Sim holds the map weapons' respawn waits, from the next map", _set_spawn_waits)
	_bind(add_cvar, "sv_native_map_volumes", true, "GameSpice Sim names the map volumes some player touches", _set_map_volumes)


static func _bind(add_cvar: Callable, cvar: String, on: bool, what: String, changed: Callable) -> void:
	add_cvar.call(cvar, "1" if on else "0", "1: %s; 0: the script's loop." % what, GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(changed)


static func _set_shot_stats(_old: String, value: String) -> void:
	shot_stats = value.to_float() >= 0.5


static func _set_effect_events(_old: String, value: String) -> void:
	effect_events = value.to_float() >= 0.5


static func _set_spectate_events(_old: String, value: String) -> void:
	spectate_recheck = 16 if value.to_float() >= 0.5 else 0


static func _set_roster_takers(_old: String, value: String) -> void:
	roster_takers = value.to_float() >= 0.5


static func _set_player_zones(_old: String, value: String) -> void:
	player_zones = value.to_float() >= 0.5


static func _set_progress_goals(_old: String, value: String) -> void:
	progress_goals = value.to_float() >= 0.5


static func _set_unlag_rows(_old: String, value: String) -> void:
	unlag_rows = value.to_float() >= 0.5


static func _set_stomps(_old: String, value: String) -> void:
	stomps = value.to_float() >= 0.5


static func _set_presence(_old: String, value: String) -> void:
	presence = value.to_float() >= 0.5


static func _set_objectives(_old: String, value: String) -> void:
	objectives = value.to_int()
	apply_objectives(_areas)


## Tells gs-objective which tick to run; it keeps the script's for a kind, set or rule with a script of its own.
## [param areas]: the mode counts people in areas, and this gs-objective can be fed.
static func apply_objectives(areas: bool) -> void:
	_areas = areas
	if ResourceLoader.exists(_OBJECTIVE_NATIVE):
		load(_OBJECTIVE_NATIVE).set(&"native_enabled", objectives >= 2 or (objectives == 1 and areas))


static func _set_knives(_old: String, value: String) -> void:
	knives = value.to_float() >= 0.5


static func _set_stat_tally(_old: String, value: String) -> void:
	if ResourceLoader.exists(_STAT_TALLY):
		load(_STAT_TALLY).set(&"native", value.to_float() >= 0.5)


static func _set_toys(_old: String, value: String) -> void:
	toys = value.to_float() >= 0.5


static func _set_grenades(_old: String, value: String) -> void:
	grenades = value.to_float() >= 0.5


static func _set_horde(_old: String, value: String) -> void:
	horde = value.to_float() >= 0.5


static func _set_round_freeze(_old: String, value: String) -> void:
	round_freeze = value.to_float() >= 0.5


static func _set_spawn_waits(_old: String, value: String) -> void:
	spawn_waits = value.to_float() >= 0.5


static func _set_map_volumes(_old: String, value: String) -> void:
	if ResourceLoader.exists(_MAP_VOLUMES):
		load(_MAP_VOLUMES).set(&"native", value.to_float() >= 0.5)


## Whether a motor row that is not marked stale can be read in place of the player's own state.
static func rows_marked() -> bool:
	if _marks < 0:
		_marks = 1 if GSAddonApi.build_level("gs_player_controller") >= _MARKS_LEVEL else 0
	return _marks == 1


## A new [param cls] when [param on] and the library has it, else null for the script's path.
static func create(on: bool, cls: StringName) -> Object:
	return ClassDB.instantiate(cls) if on and ClassDB.class_exists(cls) else null
