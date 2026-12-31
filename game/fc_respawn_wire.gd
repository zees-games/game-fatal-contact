extends GSSimFcRespawnWire
## The respawn delay on the wire: the RESPAWN_WAIT sub-kind of the MORE event, server to client.
## A victim id and the wait in milliseconds; the client counts down from the moment it arrives.

const FcKnifeEvents := preload("fc_knife_events.gd")
