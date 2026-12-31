extends "fc_events_tail.gd"

const MAP_BYTES := 64
## Rows (players, or teams) one SCORE event may carry: the scoreboard's own record limit.
const MAX_SCORE_ROWS := 512

## The score table decoding of the event wire. Split out of fc_events.gd for file size.


static func read_scores(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_scores(reader)
