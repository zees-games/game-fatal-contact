extends RefCounted
## A client has no effects layer, so the slowdown a flag's carrier predicts with is applied here, from the same base the
## effects layer uses. Only when a flag changed hands, somebody joined or tunables were written, as FcEffects does it.

const FcPlayer := preload("fc_player.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## The roster, slowdown, carriers and [member FcSideLoops.speed_writes] everybody's speed was last applied for.
var _ids: Array[int] = []
var _carry := -1.0
var _carriers: Array[int] = []
var _writes := -1


# hot-script: returns at the first test unless a flag changed hands, the roster changed or tunables were written
func apply(objectives) -> void:
	var game = objectives.game
	var ids: Array[int] = game.player_ids()
	var carriers: Array[int] = objectives.carrier_ids()
	var carry: float = objectives.ctf.rules.carrier_speed
	if FcSideLoops.effect_events and _writes == FcSideLoops.speed_writes and is_same(ids, _ids) \
			and carry == _carry and carriers == _carriers:
		return
	_ids = ids
	_carry = carry
	_carriers = carriers
	_writes = FcSideLoops.speed_writes
	for id in ids:
		var player: FcPlayer = game.player_for(id)
		if player == null or player.controller == null or player.controller.tunables == null:
			continue
		var tunables: Resource = player.controller.tunables
		if not tunables.has_meta("fc_base_speed"):
			tunables.set_meta("fc_base_speed", tunables.max_speed)
		# Only on a change: a write bumps the tunables' revision and drops the motor's cached native settings.
		var speed := float(tunables.get_meta("fc_base_speed")) * (carry if carriers.has(id) else 1.0)
		if tunables.max_speed != speed:
			tunables.max_speed = speed
