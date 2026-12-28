extends RefCounted
## Map state the server sent before this client had built the map's movers. A client builds them behind its loading cover, after it
## has joined, so the state it is sent at sign-on comes too early; dropped, it would draw every door as the map file has it, collide
## with doors that stand open and never hear of a setup phase that already runs.

## Payloads kept; a client that lacks the map's world never builds its movers and must not collect them without end.
const LIMIT := 2048

var _list: Array[Dictionary] = []


## Client side: gives [param payload] to the map's movers, or keeps it while they are not built yet or this client still runs at
## another tick rate than the one it was counted in.
func take(game, payload: Dictionary) -> void:
	if payload.get("type", "") == GSMapStateSync.TYPE_SNAPSHOT or _list.size() >= LIMIT:
		_list.clear()
	if _fits(game, payload):
		game.map_io.receive(payload)
	else:
		_list.append(payload)


## Hands over what was kept and fits now: call once the movers are built or the tick rate has changed.
func release(game) -> void:
	var kept := _list
	_list = []
	for payload in kept:
		if _fits(game, payload):
			game.map_io.receive(payload)
		else:
			_list.append(payload)


## A server from before the name and the rate were sent speaks of the map being played, at the rate it runs.
static func _fits(game, payload: Dictionary) -> bool:
	return game.map_io != null and str(payload.get("map", game.map.id)) == String(game.map.id) and int(payload.get("rate", game.tick_rate)) == game.tick_rate
