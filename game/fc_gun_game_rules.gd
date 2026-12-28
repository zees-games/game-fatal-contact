extends GSMatchRules

## Gun game's match rules: the level is a player's own score whether or not there are teams.


## A copy of [param from]'s settings under these rules, or under [param into] when another mode's own rules are given.
static func from_rules(from: GSMatchRules, into: GSMatchRules = null) -> GSMatchRules:
	var rules: GSMatchRules = into if into != null else new()
	for prop in from.get_property_list():
		if int(prop["usage"]) & PROPERTY_USAGE_STORAGE and String(prop["name"]) != "script":
			rules.set(prop["name"], from.get(prop["name"]))
	return rules


func _round_outcome(scoreboard: GSScoreboard, _teams: GSTeamManager, elapsed_sec: float) -> Outcome:
	if score_limit > 0 and scoreboard.best_score() >= score_limit:
		return Outcome.SCORE
	if time_limit_sec > 0.0 and elapsed_sec >= time_limit_sec:
		return Outcome.TIME
	return Outcome.NONE


## In a team game the side of the player furthest through the list; 0 (a free-for-all, whose winner is the
## scoreboard's leader) otherwise, or on a tie between sides at the top.
func _round_winner(scoreboard: GSScoreboard, teams: GSTeamManager) -> int:
	if not team_based or teams == null or not teams.is_team_mode():
		return 0
	var best := -2147483648
	var side := 0
	var tied := false
	for record: GSPlayerScore in scoreboard.ranked():
		if record.team <= 0:
			continue
		if record.score > best:
			best = record.score
			side = record.team
			tied = false
		elif record.score == best and record.team != side:
			tied = true
	return 0 if tied else side

