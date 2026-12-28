extends RefCounted

## The batched players' loop's event table dispatched by row (loaded by path only when the controller has it, [method
## FcNativeTick.rows_dispatch]): each row's events and its surface, modifier and simulated signals in roster order.

const LOOP_CLASS := &"GSSimControllerBatch"

static var _loop: Object = ClassDB.instantiate(LOOP_CLASS) if ClassDB.class_exists(LOOP_CLASS) else null


## Row by row: the derived events of each row's player, then the signals its end_tick held. [param ids] is the loop's
## roster (a row's entity is its index); a player gone since its row was recorded has its events skipped.
# native-twin: GSSimControllerBatch.dispatch_players
static func dispatch(events: GSFpsTickEvents, ids: Array[int], players: Dictionary) -> void:
	if _loop != null:
		_loop.call(&"dispatch_players", events, ids, players)
