extends RefCounted
## Files every player's side in gs-sim's hull world once a loop, so gs-sim judges the pairs itself: through the callable
## it asked for some 250 pairs a tick at 128 players, two sides each. Only while the pair test is gs-team's own `blocks`,
## with no `!block` requests held and no team set; a replaced rule or a subclass is still asked pair by pair.

const FcGame := preload("fc_game.gd")
const GAME_HOOKS: PackedStringArray = ["block_side", "team_of", "teams"]
const TEAM_HOOKS: PackedStringArray = ["team_of"]
const BOARD_HOOKS: PackedStringArray = ["find"]
const _NO_RECORDS: Dictionary = {}
const SYSTEM := "hull sides"


## Returns [param world], with the sides of its players filed where [param rules] allows it.
func file(world: Object, rules: GSTeamBlockRules, pair_fn: Callable) -> Object:
	if rules == null or rules.get_script() != GSTeamBlockRules or rules.team_set != null or not rules._overrides.is_empty():
		return world
	if pair_fn != Callable(rules, &"blocks"):
		return world
	var game := rules.side_fn.get_object() as FcGame
	if game != null and _filed(world, game, rules):
		return world
	var _told: bool = world.sides_asked(rules.side_fn, rules.config.team_block, rules.config.enemy_block)
	return world


## The same in gs-sim, off the scoreboard's records, while [param game] and its match answer as the stock ones do.
func _filed(world: Object, game: FcGame, rules: GSTeamBlockRules) -> bool:
	if not game.is_authority or rules.side_fn.get_method() != &"block_side" or rules.side_fn.get_bound_arguments_count() != 0:
		return false
	var node := game.match_node
	if node == null or node.teams == null or node.teams.scoreboard == null:
		return false
	if GSNativeHooks.overridden(game, FcGame, GAME_HOOKS, SYSTEM) or GSNativeHooks.overridden(node.teams, GSTeamManager, TEAM_HOOKS, SYSTEM) \
			or GSNativeHooks.overridden(node.teams.scoreboard, GSScoreboard, BOARD_HOOKS, SYSTEM):
		return false
	var records: Dictionary = _NO_RECORDS if game.teams().is_empty() else node.teams.scoreboard._records
	return world.sides_from(records, rules.config.team_block, rules.config.enemy_block)
