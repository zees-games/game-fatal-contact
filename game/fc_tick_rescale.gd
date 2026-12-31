## Moves every tick-counted value of a running game to a new tick rate, in place, so a rate change never restarts a round: stamps keep their
## distance from now in seconds, durations their length and per-tick amounts their amount per second. The game tick counter never changes.
## Not rescaled: `_died_tick` and the unlag history, which are view tick numbers: the history is kept, so a shot in flight still finds its targets.

## Call after [method FcGame.set_tick_rate]. [param bot_minds] holds the bots' minds (may be null).
## [param player_tick] is the players' tick where not the game's: a networked client's game tick stays near 0 while weapons
## are stamped with the predicted tick, and rescaling about it left the client drawing no shot.
static func apply(game: Object, old: int, rate: int, bot_minds: Object = null, player_tick: int = -1) -> void:
	if game != null:
		GSSimFcTickGame.rescale_ticks(game, old, rate, bot_minds, player_tick)
