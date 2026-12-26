## The server cvars for the radar (`mp_radar*`). Every client draws from them, so they travel in RULES.
extends "fc_nameplate_cvars.gd"

## cvar -> [rule key, what it means, lowest, highest]; NAN is no bound.
const RADAR_CVARS := {
	"mp_radar": ["radar", "The radar (1, the default) or none for anybody (0)", 0.0, 1.0],
	"mp_radar_team": ["radar_team", "Team-mates on the radar (1, the default) or not (0)", 0.0, 1.0],
	"mp_radar_enemy": ["radar_enemy", "Enemies on the radar (1, the default) or not (0)", 0.0, 1.0],
	"mp_radar_always": ["radar_always", "Enemies on the radar at all times (1). 0, the default: only where they fired a gun, for mp_radar_shot_time seconds", 0.0, 1.0],
	"mp_radar_shot_time": ["radar_shot_time", "Seconds an enemy's dot stays where it fired (2.5 is the default)", 0.0, NAN],
	"mp_radar_shot_fade": ["radar_shot_fade", "Seconds of mp_radar_shot_time spent fading out (0.75 is the default; 0 = a hard cut)", 0.0, NAN],
	"mp_radar_range": ["radar_range", "Metres from the player to the radar's edge (30 is the default; 0 = the whole map)", 0.0, NAN],
	"mp_radar_floor_height": ["radar_floor_height", "Metres above or below at which a player counts as on another floor (2.5 is the default; 0 = never)", 0.0, NAN],
	"mp_radar_floor_alpha": ["radar_floor_alpha", "How solid a dot on another floor is, 0 to 1 (0.35 is the default)", 0.0, 1.0],
	"mp_radar_buildings": ["radar_buildings", "The map's walls and buildings on the radar (1, the default) or not (0)", 0.0, 1.0],
}


func _add_radar_cvars() -> void:
	for cvar in RADAR_CVARS:
		var row: Array = RADAR_CVARS[cvar]
		var key: String = row[0]
		var start := float(FcGame.SHOW_DEFAULTS[key])
		var cv := add_cvar(
			cvar, str(start), row[1], GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED)
		cv.with_min(float(row[2]))
		if not is_nan(float(row[3])):
			cv.with_max(float(row[3]))
		cv.changed.connect(
			func(_old: String, new_value: String) -> void:
				game.set_movement_rules({key: new_value.to_float()})
				log_info("radar rule changed", {"rule": key, "value": new_value})
		)
