extends "fc_net_bridge_link.gd"

const FcNetCommand := preload("fc_net_command.gd")

## The server side of a late or dropped fire command: what the input buffer skipped is queued in gs-sim and
## fired on a later command with the view the shooter drew.


## The late taps and releases of every peer, a [code]GSSimFcLateFires[/code]: [code]receive_input[/code] notes each packet in it and
## [code]GSSimFcNetInput[/code] takes from it.
var late_shots: Object = ClassDB.instantiate(&"GSSimFcLateFires")
## Late shots fired on the tick after they arrived, and late shots too old to fire.
var late_fire_honoured := 0
var late_fire_dropped := 0
## Taps the input buffer dropped past its capacity and queued to fire on their own tick ([code]GSSimFcLateFires.overflow[/code]).
var overflow_fires_queued := 0

## The least number of ticks after its own a late shot is still fired (a quarter second at 64 Hz); see [method late_fire_max_ticks].
const LATE_FIRE_MAX_TICKS := 16


## How many ticks after its own a late shot is still fired: the shot rewind's window (`fc_max_unlag_ms`, at most [constant
## FcGame.COLLISION_LAG_MAX_SEC], 32 ticks at 66 Hz), never under [constant LATE_FIRE_MAX_TICKS].
func late_fire_max_ticks() -> int:
	if game == null or game.max_unlag_ms <= 0.0:
		return LATE_FIRE_MAX_TICKS
	return maxi(LATE_FIRE_MAX_TICKS, ceili(minf(game.max_unlag_ms * 0.001, FcGame.COLLISION_LAG_MAX_SEC) * float(game.tick_rate)))


## `[at, older, span]`, the view [method remote_feet] reads every other player at for [param mover_id] on [param tick];
## empty on a client, with the trace on, or with no lag to read at. Fills [member FcGame.remote_wire].
func remote_view(mover_id: int, tick: int) -> PackedFloat64Array:
	var mover: FcPlayerNet = _behaviours.get(mover_id)
	if solid_trace or mover == null or game == null or net == null or not net.is_server or net.config == null:
		return PackedFloat64Array()
	var lag := game.collision_lag(mover.last_view_lag)
	if lag < 0.0:
		return PackedFloat64Array()
	game.remote_wire[0] = net.config.world_extent
	game.remote_wire[1] = net.config.position_bits()
	return PackedFloat64Array([float(tick) - lag, _view_older(mover, tick, lag), mover.last_view_span])
