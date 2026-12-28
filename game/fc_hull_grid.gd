extends RefCounted
## Where the players stand while the players' loop runs, for [method FcGame.solid_hulls_for]: the cells of gs-sim's
## `GSSimHullWorld`, filed once a tick and moved by one player after that player's turn, so a player moved earlier in
## the tick is found where it moved to. The caller tests in roster order, so the answer is the full scan's.

## Players are typed as Node3D on purpose: fc_player.gd reaches this file through
## fc_player_state.gd, and a typed reference back closes a parser cycle GDScript never frees.

## Players the batched loop found changed by another player's turn (dead, moved or pushed after its own preparation):
## one whole tick after another would have ticked them differently. A match counts none.
static var batch_faults := 0
## Motor ticks the batch ran, for the tests and the bench.
static var batch_rows := 0
## Idle weapon flushes the demo statistics forced, for the tests.
static var post_flushes := 0

## True while the players' loop runs over a filed hull world.
var live := false
## This tick's hull world (`GSSimHullWorld`).
var _native: Object = null


## Starts the loop with the cells of [param world], which filed the roster in its own `begin`; null files nobody.
func begin_native(world: Object) -> void:
	_native = world
	live = world != null


## Whether gs-sim's calls re-file every player themselves.
func files_alone() -> bool:
	return live


## The end of [param p]'s turn in the players' loop: re-filed in the cells, standing at [param feet] in [param world]
## for the gathers when [param move_feet], and not alive there when it died.
func turned(world: Object, _id: int, p: Node3D, feet: Vector3, move_feet: bool, alive: bool) -> void:
	world.turn(p.hull_slot, feet.x, feet.y, feet.z, move_feet, not alive)


## Roster indices, ascending, of every player filed within [param reach_sq] (squared metres) of [param at], and some farther: the caller's own distance test decides.
func near(at: Vector3, reach_sq: float) -> Array:
	return Array(_native.near(at.x, at.z, reach_sq))
