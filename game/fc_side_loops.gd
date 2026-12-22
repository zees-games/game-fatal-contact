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

## GameSpice Stats' summing class, by path: the pinned addon may be older than it.
const _STAT_TALLY := "res://addons/gs_stats/runtime/gs_stats_tally.gd"


static func bind_cvars(add_cvar: Callable) -> void:
	_bind(add_cvar, "sv_native_shot_stats", shot_stats, "GameSpice Sim counts the shots and classes the misses, from the next match", _set_shot_stats)
	_bind(add_cvar, "sv_effect_events", effect_events, "effect speeds are written when something changed them", _set_effect_events)
	_bind(add_cvar, "sv_spectate_events", spectate_recheck > 0, "a spectator's target is looked at when somebody dies, spawns or leaves, and four times a second", _set_spectate_events)
	_bind(add_cvar, "sv_native_stat_tally", true, "GameSpice Sim sums the stat readings, from the next map", _set_stat_tally)
	_bind(add_cvar, "sv_native_drop_takers", roster_takers, "GameSpice Sim names the players near a pickup from their own rows", _set_roster_takers)
	_bind(add_cvar, "sv_native_zones", player_zones, "GameSpice Sim names the players near a hurt volume, a resupply locker or the jail's button", _set_player_zones)
	_bind(add_cvar, "sv_native_progress", progress_goals, "GameSpice Sim holds each player's goals and playtime", _set_progress_goals)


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


static func _set_stat_tally(_old: String, value: String) -> void:
	if ResourceLoader.exists(_STAT_TALLY):
		load(_STAT_TALLY).set(&"native", value.to_float() >= 0.5)


## A new [param cls] when [param on] and the library has it, else null for the script's path.
static func create(on: bool, cls: StringName) -> Object:
	return ClassDB.instantiate(cls) if on and ClassDB.class_exists(cls) else null
