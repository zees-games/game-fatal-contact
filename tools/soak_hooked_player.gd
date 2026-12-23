extends "../game/fc_player.gd"
## A player whose game script overrides a per-tick hook, for the soak's `--hooked N`: it counts its calls and runs the
## stock body, so native passes that skipped the override show as missing calls.

var hook_calls := 0


func pre_head(tick: int, movement_command: GSFpsCommand, row: PackedFloat64Array, at: int) -> void:
	hook_calls += 1
	super(tick, movement_command, row, at)


func pre_row(tick: int, delta: float, movement_command: GSFpsCommand, row: PackedFloat64Array, at: int) -> void:
	hook_calls += 1
	super(tick, delta, movement_command, row, at)


func tick_pre(tick: int, movement_command: GSFpsCommand) -> void:
	hook_calls += 1
	super(tick, movement_command)
