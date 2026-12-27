extends RefCounted
## Counts of the players call's roster fill (fc_roster_fill.gd, docs/native-server-tick.md).

## Players calls since start whose rows were filled before the controller batch.
static var fill_calls := 0
## Of those, the ones answered from state columns.
static var states_calls := 0

## Rows the roster fill answered, and those that sat the tick out.
var filled := Vector2i.ZERO


## Counts one call whose [param count] rows gs-sim filled and answered itself, [param sat] of them sitting the tick out.
func tally_native(count: int, sat: int) -> void:
	states_calls += int(count > 0)
	filled += Vector2i(count, sat)
