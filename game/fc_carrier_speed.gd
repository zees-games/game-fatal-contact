extends RefCounted
## A client has no effects layer, so the slowdown a flag's carrier predicts with is applied here, by the same gs-sim pass
## the effects layer uses, with no scales of its own.

const FcSideLoops := preload("fc_side_loops.gd")

var _speeds: Object = FcSideLoops.make_native(&"GSSimFcMoveSpeed", &"apply")


func _init() -> void:
	if _speeds != null:
		_speeds.set_told(true)


func apply(objectives: Node) -> void:
	if _speeds != null:
		var game: Node = objectives.game
		_speeds.apply(game, null, game.player_ids(), FcSideLoops.speed_writes)
