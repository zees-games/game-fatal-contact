extends RefCounted
## Map state the server sent before this client had built the map's movers. A client builds them behind its loading cover, after it
## has joined, so the state it is sent at sign-on comes too early; dropped, it would draw every door as the map file has it, collide
## with doors that stand open and never hear of a setup phase that already runs.

## Payloads kept; a client that lacks the map's world never builds its movers and must not collect them without end.
const LIMIT := 2048

var _list: Array[Dictionary] = []


## Client side: gives [param payload] to the map's movers, or keeps it until [method release] when they are not built yet.
func take(game, payload: Dictionary) -> void:
	if game.map_io != null and _fits(game, payload):
		game.map_io.receive(payload)
		return
	if _list.size() >= LIMIT:
		_list.clear()
	_list.append(payload)


## Hands over what was kept for the map [param game] has just built, and lets the rest go.
func release(game) -> void:
	var kept := _list
	_list = []
	if game.map_io == null:
		return
	for payload in kept:
		if _fits(game, payload):
			game.map_io.receive(payload)


## A server from before the name was sent speaks of the map being played.
static func _fits(game, payload: Dictionary) -> bool:
	return game.map != null and str(payload.get("map", game.map.id)) == String(game.map.id)
