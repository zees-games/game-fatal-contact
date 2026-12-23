extends RefCounted

## What FcGame's tick asks of the play statistics ([code]fc_demo_stats.gd[/code], which extends this):
## a base it can name without compiling the statistics, which name gs-bot-record's classes. Every
## method here is a no-op; the statistics override them.

const WHOLE_NONE := 0
const WHOLE_READ := 1
const WHOLE_ALL := 2


## Whether [method after] reads anything of [param _player] this tick: true here, so nothing is skipped.
func after_reads(_player: Object) -> bool:
	return true


## Whose turns this tick must end in [method after]: WHOLE_ALL everyone's, WHOLE_READ those [method after_reads] names,
## WHOLE_NONE nobody's. The other turns may be taken in gs-sim's runs, without [method after].
func whole_turns() -> int:
	return WHOLE_ALL


## Before a tick's players: what [method after] would do whoever it is called for.
func begin_tick() -> void:
	pass


## After [param _player] simulated a tick with [param _move] and [param _fire].
func after(_id: int, _player: Object, _move: GSFpsCommand, _fire: GSWeaponCommand, _tick: int) -> void:
	pass


## Once a frame.
func process(_delta: float) -> void:
	pass


## Breaks the callables pointing back at the statistics.
func release() -> void:
	pass
