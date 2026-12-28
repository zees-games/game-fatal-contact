extends RefCounted
## What gs-weapon's arsenal has gs-sim do in this game, set once when the script loads.


const _ARSENAL_SCRIPT := preload("res://addons/gs_weapon/runtime/gs_weapon_arsenal.gd")


## Whether the idle and cooling lanes also take the tick a trigger comes up on, a trigger held through a switch and a held
## burst between its shots (gs-weapon 87, fc-weapons 75, gs-sim's set_wide). The same weapon state.
static var wide_lanes := false


## The wide lanes.
static func _static_init() -> void:
	var level := GSAddonApi.build_level("gs_weapon")
	var arsenal_script: Script = _ARSENAL_SCRIPT
	if level >= 87 and GSAddonApi.build_level("fc_weapons") >= 75:
		wide_lanes = arsenal_script.call(&"set_wide_lanes", true)  # perf-lint: allow dynamic_call gs-weapon below 87 has no set_wide_lanes; once at load
