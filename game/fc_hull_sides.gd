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

## Whether the library reads the sides itself; -1 not asked yet.
var _reads: int = -1
## Each roster slot's side (0 none), and the number each side text got.
var _sides := PackedInt64Array()
var _side_ids: Dictionary[String, int] = {}


## Returns [param world], with the sides of [param ids] filed where [param rules] allows it.
# hot-script: hands gs-sim the game's answer for each player once a tick; the pairs are judged in GSSimHullWorld
func file(world: Object, ids: PackedInt64Array, rules: GSTeamBlockRules, pair_fn: Callable) -> Object:
	if rules == null or rules.get_script() != GSTeamBlockRules or rules.team_set != null or not rules._overrides.is_empty():
		return world
	if pair_fn != Callable(rules, &"blocks") or not world.has_method(&"sides"):  # perf-lint: allow dynamic_call once a tick, an older gs-sim has none
		return world
	var game := rules.side_fn.get_object() as FcGame
	if game != null and _filed(world, game, rules):
		return world
	var n := ids.size()
	if _sides.size() != n:
		var _sized := _sides.resize(n)
	var side_fn := rules.side_fn
	for i in n:
		var side: Variant = side_fn.call(ids[i]) if side_fn.is_valid() else null  # perf-lint: allow dynamic_call once a player, not twice a pair
		var text := "" if side == null else str(side)  # perf-lint: allow string_build a String already, as gs-team's _side
		var at: int = 0
		if text != "":
			at = _side_ids.get(text, 0)
			if at == 0:
				at = _side_ids.size() + 1
				_side_ids[text] = at
		_sides[i] = at
	var _told: bool = world.sides(_sides, rules.config.team_block, rules.config.enemy_block)
	return world


## The same in gs-sim, off the scoreboard's records, while [param game] and its match answer as the stock ones do.
func _filed(world: Object, game: FcGame, rules: GSTeamBlockRules) -> bool:
	if _reads < 0:
		_reads = int(ClassDB.class_has_method(&"GSSimHullWorld", &"sides_from"))
	if _reads == 0 or not game.is_authority or rules.side_fn.get_method() != &"block_side" or rules.side_fn.get_bound_arguments_count() != 0:
		return false
	var node := game.match_node
	if node == null or node.teams == null or node.teams.scoreboard == null:
		return false
	if GSNativeHooks.overridden(game, FcGame, GAME_HOOKS, SYSTEM) or GSNativeHooks.overridden(node.teams, GSTeamManager, TEAM_HOOKS, SYSTEM) \
			or GSNativeHooks.overridden(node.teams.scoreboard, GSScoreboard, BOARD_HOOKS, SYSTEM):
		return false
	var records: Dictionary = _NO_RECORDS if game.teams().is_empty() else node.teams.scoreboard._records
	return world.sides_from(records, rules.config.team_block, rules.config.enemy_block)
