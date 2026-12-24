@tool
extends Node3D
## What of a player decides whether gs-sim may answer his turn from resident rows ([code]FcWalkRows[/code]). A write that
## changes one shuts his gate there at once ([method FcPlayerRow.gate_moved]); the next tick's pass works it out again.

const FcPlayerRow := preload("fc_player_row.gd")
const FcMap := preload("../maps/fc_map.gd")
## How far under an imported map's bounds a player is counted as out of it, metres.
const FALL_OUT_DEPTH := 10.0

## This player's row in gs-sim's resident state table; unbound (every push a no-op) off the native server tick.
var state_row := FcPlayerRow.new()
## Set by the objectives each tick while this player carries a flag under the one-handed rule.
var flag_one_hand := false:
	set(value):
		if value != flag_one_hand:
			flag_one_hand = value
			state_row.gate_moved()
## Set when a grenade left the hand with the trigger held ([code]FcGrenadeCook[/code]); shuts the quiet turns, which
## copy the command unfiltered.
var nade_latch := false:
	set(value):
		if value != nade_latch:
			nade_latch = value
			state_row.gate_moved()
## Whether the map's starting state has been applied to [code]flashlight[/code] yet.
var flashlight_ready: bool = false:
	set(value):
		if value != flashlight_ready:
			flashlight_ready = value
			state_row.gate_moved()
var _flashlight_held: bool = false:
	set(value):
		if value != _flashlight_held:
			_flashlight_held = value
			state_row.gate_moved()
## The flashlight config the switch obeys; set only where the game decides (offline, the server).
var flashlight_cfg: GSFlashlightConfig = null:
	set(value):
		if value != flashlight_cfg:
			flashlight_cfg = value
			state_row.gate_moved()
## With `sv_rust_tick` on, [code]FcRustTick[/code] steps this player's flashlight after the players' turns: whether it does,
## whether this tick left a step for it, and that step's button (now and the tick before) and life.
var rust_lamp := false
var rust_lamp_due := false
var rust_lamp_press := false
var rust_lamp_was := false
var rust_lamp_alive := false
var _map: FcMap = null:
	set(value):
		if value != _map:
			_map = value
			state_row.gate_moved()
## A late shot's own aim (yaw, pitch), used for one tick in place of the current view; NAN x means none.
var late_fire_aim := Vector2(NAN, 0.0):
	set(value):
		var moved := is_nan(value.x) != is_nan(late_fire_aim.x)
		late_fire_aim = value
		if moved:
			state_row.gate_moved()
## How many ticks before this one the late shot's own command was (server side, 0: none). The weapon tick counts the
## cadence from that tick, as the shooter's client did, or his next tap on time is refused that many ticks early.
var late_fire_behind: int = 0:
	set(value):
		if value != late_fire_behind:
			late_fire_behind = value
			state_row.gate_moved()
## The weapon a client's firing command says it fired with (FcNetCommand.weapon, [method FcContent.weapon_index]), settled in hand
## before this tick's weapon tick judges the shot; 0 for none. Set on the authority only, used for one tick.
var fire_weapon: int = 0:
	set(value):
		if value != fire_weapon:
			fire_weapon = value
			state_row.gate_moved()
var hull_slot: int = -1:
	set(value):
		if value != hull_slot:
			hull_slot = value
			state_row.gate_moved()
var _fall_out_depth := FALL_OUT_DEPTH:
	set(value):
		if value != _fall_out_depth:
			_fall_out_depth = value
			state_row.gate_moved()
## Whether this player's rig was built with a view model (set by [code]_build_rig[/code]).
var _rig_viewed := false:
	set(value):
		if value != _rig_viewed:
			_rig_viewed = value
			state_row.gate_moved()
## This tick's weapon turn is taken by GSSimWorld after everyone has moved (fc_rust_weapons.gd).
var rust_turn := false
