## The respawn delay cvars (fc_respawn_delay.gd). Split out of fc_module_cvars.gd for the size gate.
extends RefCounted

const FcRespawnDelay := preload("fc_respawn_delay.gd")


## `fc_respawn_min`, `fc_respawn_max` and per team `fc_respawn_min_team<N>`, `fc_respawn_max_team<N>`: see [FcRespawnDelay].
## Seconds; 0 is unset, and every one at 0 leaves `fc_respawn_delay_sec` in charge. A negative value is refused by the cvar.
## A default is what the game already holds, so the start menu's choice shows in the console.
static func register(module) -> void:
	var delay: FcRespawnDelay = module.game.respawn_delay
	var flags := GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	var set_value := func(is_max: bool, team: int, new_value: String) -> void:
		var sec := maxf(new_value.to_float(), 0.0)
		if team == 0:
			if is_max:
				delay.max_sec = sec
			else:
				delay.min_sec = sec
		else:
			(delay.team_max if is_max else delay.team_min)[team] = sec
		var r := delay.range_for(maxi(team, 1))
		if r.y > 0.0 and r.y < r.x:
			GSLog.error("fc_respawn_cvars", "fc_respawn_max is below fc_respawn_min, the minimum is used as a fixed delay", {"team": team, "min": r.x, "max": r.y})
		module.log_info("respawn delay changed", {"team": team, "max": is_max, "seconds": sec})
	module.add_cvar("fc_respawn_min", "0",
		"Respawn delay after a death, seconds, overriding fc_respawn_delay_sec: the shortest wait, or the fixed wait when fc_respawn_max is 0 or equal; 0 leaves fc_respawn_delay_sec in charge",
		flags).with_min(0.0).changed.connect(func(_old: String, v: String) -> void: set_value.call(false, 0, v))
	module.add_cvar("fc_respawn_max", "0",
		"Respawn delay after a death, seconds: the longest wait, picked at random between fc_respawn_min and this; 0 means a fixed fc_respawn_min",
		flags).with_min(0.0).changed.connect(func(_old: String, v: String) -> void: set_value.call(true, 0, v))
	for team in range(1, FcRespawnDelay.TEAMS + 1):
		module.add_cvar("fc_respawn_min_team%d" % team, str(float(delay.team_min.get(team, 0.0))),
			"fc_respawn_min for team %d only (1 Red, 2 Blue); 0 uses fc_respawn_min" % team,
			flags).with_min(0.0).changed.connect(func(_old: String, v: String) -> void: set_value.call(false, team, v))
		module.add_cvar("fc_respawn_max_team%d" % team, "0",
			"fc_respawn_max for team %d only; 0 uses fc_respawn_max" % team,
			flags).with_min(0.0).changed.connect(func(_old: String, v: String) -> void: set_value.call(true, team, v))
