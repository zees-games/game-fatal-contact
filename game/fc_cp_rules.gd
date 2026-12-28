extends GSMatchRules

## Control point's match rules: when the clock runs out level on a map one side began holding whole, that side kept it and wins.

## The side that held every point when the round went live, 0 when the points were shared (FcControlPoints.note_holder).
var holder := 0


# hot-script: rules one comparison until the clock is out
func _round_outcome(scoreboard: GSScoreboard, teams: GSTeamManager, elapsed_sec: float) -> Outcome:
	if holder > 0 and time_limit_sec > 0.0 and elapsed_sec >= time_limit_sec and scoreboard.team_score(1) == scoreboard.team_score(2):
		# The round's one point, so the score says who won it.
		scoreboard.add_team_score(holder, 1)
	return super._round_outcome(scoreboard, teams, elapsed_sec)
