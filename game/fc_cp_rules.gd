extends GSMatchRules

## Control point's match rules: when the clock runs out level on a map one side began holding whole, that side kept it and wins. gs-sim's
## `match_tick/modes.rs` gives it the round's one point.

## The side that held every point when the round went live, 0 when the points were shared (FcControlPoints.note_holder).
var holder := 0
