extends RefCounted
## Switches the roster passes that take whole turns off and back on, for the suites of the per-player lanes under them: with
## the passes on, those lanes are asked about almost nobody, and a match that counts them would prove nothing.

const FcRosterLeave := preload("../game/fc_roster_leave.gd")
const FcRosterTurn := preload("../game/fc_roster_turn.gd")
const FcRustTick := preload("../game/fc_rust_tick.gd")
const FcSettledPass := preload("../game/fc_settled_pass.gd")
const FcSpreadPass := preload("../game/fc_spread_pass.gd")
const FcWalkRows := preload("../game/fc_walk_rows.gd")

## [script, its switch]. The settled pass has two: quiet turns run on with the settled ones off.
const SWITCHES: Array[Array] = [[FcRustTick, &"enabled"], [FcRosterTurn, &"enabled"], [FcRosterLeave, &"enabled"],
	[FcSettledPass, &"enabled"], [FcSettledPass, &"turns_enabled"], [FcSpreadPass, &"enabled"], [FcWalkRows, &"enabled"]]

var _was: Array[bool] = []


## Every pass off, until [method restore]. [param keep]: the ones left as they are, for a suite whose lane runs inside one.
func off(keep: Array[GDScript] = []) -> void:
	assert(_was.is_empty(), "off() twice would forget what the switches were")
	for entry in SWITCHES:
		var script: GDScript = entry[0]
		_was.append(bool(script.get(entry[1])))
		if script not in keep:
			script.set(entry[1], false)


func restore() -> void:
	for i in _was.size():
		var script: GDScript = SWITCHES[i][0]
		script.set(SWITCHES[i][1], _was[i])
	_was.clear()
