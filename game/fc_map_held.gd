extends GSSimFcMapHeld
## Map state the server sent before this client had built the map's movers. A client builds them behind its loading cover, after it
## has joined, so the state it is sent at sign-on comes too early; dropped, it would draw every door as the map file has it, collide
## with doors that stand open and never hear of a setup phase that already runs.

## Payloads kept; a client that lacks the map's world never builds its movers and must not collect them without end.
const LIMIT := 2048

var _list: Array[Dictionary] = []
var _snapshot_type: String = GSMapStateSync.TYPE_SNAPSHOT
