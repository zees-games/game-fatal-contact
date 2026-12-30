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

## The least number of ticks after its own a late shot is still fired (a quarter second at 64 Hz); more with a longer `fc_max_unlag_ms` (GameSpice Sim's late_fires.rs).
const LATE_FIRE_MAX_TICKS := 16
