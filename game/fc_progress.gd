extends Node

const FcAwardStore := preload("fc_award_store.gd")
const FcAwards := preload("fc_awards.gd")
const FcBoards := preload("fc_boards.gd")
const FcPlayer := preload("fc_player.gd")
const FcStats := preload("fc_stats.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcGoalTable := preload("fc_goal_table.gd")
const FcLoadoutIdentity := preload("fc_loadout_identity.gd")
## Mirrors FcGame.BOT_SESSION_BASE (fc_game_vars.gd); a preload of the game here would close a
## parser cycle that GDScript never frees.
const BOT_SESSION_BASE := 900_000_000

## What a player keeps when the match ends: statistics, achievements and boards.
##
## [b]Three addons that have never heard of each other, joined in one file.[/b]
## gs-stats counts, gs-achievements decides what counting earns you, and
## gs-leaderboard orders what was counted. None of them knows what a kill is; all
## three know what a number is. This node is the only place in the project that knows
## both, and it is deliberately a node rather than lines in [FcModule] because a
## listen server, a dedicated server and the headless suite all want it and only one of
## them has a [GSServer].
##
## [codeblock]
## var progress := FcProgress.new()
## add_child(progress)
## progress.attach(game)
## progress.begin(session.userid, session.display_name)
## [/codeblock]
##
## [b]The link between stats and achievements is not a signal connection.[/b] gs-stats'
## `recorded` carries the player's SESSION total — its whole design is that a session is
## what a server counts and a delta is what it reports — and an achievement is about a
## lifetime. Wiring one into the other directly adds the running total to the lifetime
## total on every kill: two after the second, five after the third, nine after the
## fourth. [GSAchievementStatsLink] exists for exactly that and it is what is used
## here; the reason it is worth a paragraph is that the wrong version compiles, runs,
## and is only visibly wrong to somebody who reads a player's numbers a week later.

const CHANNEL := "arena.progress"

## Emitted when a player unlocks something, so a HUD can say so.
signal award_unlocked(player_id: int, achievement: GSAchievement)

@export_group("Reporting")

## Send statistics and unlocks to the backbone. Off by default, like both addons'.
@export var report_to_backbone: bool = false

@export_range(0.0, 600.0, 5.0) var report_interval: float = 30.0

## Where the boards live; null builds one layered from [constant BOARDS_CONFIG_PATH].
var boards_config: GSBoardsConfig = null

const BOARDS_CONFIG_PATH := "user://arena_boards.json"

@export_group("Storage")

## Where achievement progress is kept. Empty is the tracker's own [member GSAchievementTracker.store_directory].
@export_dir var progress_dir: String = ""

const STATS_SERVICE := &"gs_stats_tracker"

var stats: GSStatsTracker = null
## Flushes when reporting was switched on after the tracker started (it only makes its own timer at start).
var _report_timer: Timer = null
var achievements: GSAchievementTracker = null
var boards: GSLeaderboardManager = null

## The differencer between the two. See the class note.
var link: GSAchievementStatsLink = null

## Typed as its native base on purpose: a typed reference back to fc_game.gd closes a
## preload cycle, and GDScript never frees the parser trees of scripts in a cycle (CI perf-smoke mem_mb).
var _game: Node = null

## func(userid) -> GSClientSession, set by the module. With it a player's numbers are filed under
## gs-game's stable per-server key; without it (or no session), the seat's [method FcGame.storage_key].
var session_fn: Callable = Callable()

## gs-game's key resolver, shared by every game; Fatal Contact drives its own tracker, so no sessions open.
var stats_keys := GSGameStatsFeed.new()

var _kill_feed: GSStatsEventFeed = null
## The feed holds hits, penetrations, wall passes and shots until the combat tick applies them.
var held_stats := false
## The one points score; amounts live in gs-stats' source table, the game only reports events.
var points: GSStatsPoints = null
## The skill rank (gs-stats' GSStatsRank): weighted stats or Elo, chosen by the fc_rank cvar.
var rank: GSStatsRank = null
## player id -> key, asked of [member key_fn] once per stay; key -> player id, its inverse.
var _keys: Dictionary = {}
var _ids: Dictionary = {}

## player id -> seconds of playtime not yet filed as a whole second.
var _playtime: Dictionary = {}
## Holds the seconds above and every player's goals while `sv_native_progress` is on.
var _goals := FcGoalTable.new()

## player id -> kills so far this round.
var _round_kills: Dictionary = {}

var _attached: bool = false

## Whether the combat and match signals of the CURRENT world are connected.
var _bound: bool = false


## Builds the three trackers and connects them to the game.
##
## Call once, after this node is in the tree. [param game] must already have run
## [method FcGame.setup] — the combat manager is what the shot and damage counters
## hang off, and it does not exist before then.
func attach(game: Node) -> GSResult:
	if _attached:
		return GSResult.fail(GSError.CODE_STATE, "Already attached.")

	if game == null or game.combat == null or game.match_node == null:
		return GSResult.fail(
			GSError.CODE_STATE,
			"FcProgress needs a game that has been set up.",
		)

	_game = game

	var built := _build()

	if not built.ok:
		return built

	game.player_killed.connect(_on_killed)
	game.drops.points_collected.connect(func(taker: int, value: int) -> void:
		var _got := points.award(taker, GSStatsPoints.SOURCE_PICKUP, float(value)))
	bind_world()

	_attached = true
	return GSResult.success(self)


## Connects to the combat manager and the match node the game is running right now.
##
## [b]Separate from [method attach] because those two objects do not survive a map
## change.[/b] [method FcGame.change_map] frees both and builds new ones, and a
## progress node still connected to the old pair counts nothing afterwards — silently,
## because a signal that is never emitted is indistinguishable from a quiet game.
##
## The game's own `player_killed` is NOT re-bound here: the game outlives its world, so
## that connection is made once in [method attach] and stays. Deliberately not
## gs-match's `kill_recorded` either — the game emits `player_killed` AFTER the
## scoreboard and the feed have seen it, which is the moment the entry's `streak` field
## is correct.
func bind_world() -> void:
	if _game == null or _game.combat == null or _game.match_node == null:
		return

	_game.combat.shot_resolved.connect(_on_shot_resolved)
	_game.combat.damage_applied.connect(_on_damage_applied)
	_game.match_node.round_started.connect(_on_round_started)
	_game.match_node.round_ended.connect(_on_round_ended)
	_game.match_node.match_ended.connect(_on_match_ended)

	_bound = true


## Disconnects from the current world. Called before the game frees it.
func unbind_world() -> void:
	if not _bound or _game == null:
		return

	if _game.combat != null and is_instance_valid(_game.combat):
		_game.combat.shot_resolved.disconnect(_on_shot_resolved)
		_game.combat.damage_applied.disconnect(_on_damage_applied)

	if _game.match_node != null and is_instance_valid(_game.match_node):
		_game.match_node.round_started.disconnect(_on_round_started)
		_game.match_node.round_ended.disconnect(_on_round_ended)
		_game.match_node.match_ended.disconnect(_on_match_ended)

	_bound = false


## [method unbind_world] and [method bind_world], for a caller that has just swapped
## the world between them.
func rebind_world() -> void:
	unbind_world()
	bind_world()


## Turns stats, achievement and board reporting on or off (cvar stats_report). The STATS_WRITE token stays in the client.
func set_reporting(on: bool) -> GSResult:
	if stats == null:
		return GSResult.fail(GSError.CODE_STATE, "There is no stats tracker.")

	if not on:
		stats.report_to_backbone = false
		FcBoards.follow_stats(achievements, boards, false)
		return GSResult.success(false)

	if stats.reporter.client == null:
		stats.reporter.client = GSRegistry.get_service(&"gs_backbone_client")

	if not stats.reporter.is_available():
		stats.report_to_backbone = false
		GSLog.info(CHANNEL, "stats reporting needs a backbone client with STATS_WRITE; staying off")
		return GSResult.fail(GSError.CODE_STATE, "No backbone client to report stats through.")

	stats.report_to_backbone = true
	FcBoards.follow_stats(achievements, boards, true, stats.reporter.client)

	if _report_timer == null and report_interval > 0.0 and stats.get_node_or_null("ReportTimer") == null:
		_report_timer = Timer.new()
		_report_timer.name = "StatsReportTimer"
		_report_timer.wait_time = report_interval
		_report_timer.autostart = true
		_report_timer.timeout.connect(func() -> void: stats.flush())
		add_child(_report_timer)

	GSLog.info(CHANNEL, "stats reporting on")
	return GSResult.success(true)


func _exit_tree() -> void:
	if stats != null:
		GSRegistry.unregister_instance(STATS_SERVICE, stats)
		# The tracker (a child, so already out) has just merged and finished its store; this covers one that never entered the tree.
		if stats.store != null:
			stats.store.finish()
	if achievements != null and achievements.store is FcAwardStore:
		(achievements.store as FcAwardStore).finish()


func _build() -> GSResult:
	stats = GSStatsTracker.new()
	stats.name = "Stats"
	stats.schema = FcStats.schema()
	stats.report_to_backbone = report_to_backbone
	stats.report_interval = report_interval
	stats.define_on_start = true
	# Before add_child, so the tracker's flush timer also writes the store.
	if _game != null and _game.stats_file != "":
		stats.store = GSStatsStoreFile.new(_game.stats_file)
	add_child(stats)
	_build_kill_feed()
	points = GSStatsPoints.new()
	points.stat_id = FcStats.POINTS
	points.record_fn = func(who: Variant, stat: StringName, value: float) -> void: record(int(who), stat, value)
	rank = GSStatsRank.new()
	rank.stat_id = FcStats.RANK_SCORE
	rank.terms = [
		{"stat": String(FcStats.KILLS), "weight": 1.0},
		{"stat": String(FcStats.DEATHS), "weight": -0.5},
		{"stat": String(FcStats.HEADSHOTS), "weight": 0.5},
		{"stat": String(FcStats.POINTS), "weight": 0.01},
	]
	rank.record_fn = func(who: Variant, stat: StringName, value: float) -> void: record(int(who), stat, value)
	rank.key_fn = func(who: Variant) -> StringName: return StringName(_key_of(int(who)))
	# gs-game's GSGameStatsFeed and anything else duck-typed finds the tracker by this name.
	GSRegistry.register(STATS_SERVICE, stats)

	var stats_started := stats.start()

	if not stats_started.ok:
		return stats_started.wrap("Fatal Contact stats tracker could not start")

	achievements = GSAchievementTracker.new()
	achievements.name = "Achievements"
	achievements.catalogue = FcAwards.catalogue()
	achievements.report_to_backbone = report_to_backbone
	achievements.autosave_interval = report_interval
	# Registered under its own service name so nothing else has to be handed one; the
	# tracker publishes itself, which is how a console command finds it.
	achievements.register_as = GSAchievementTracker.SERVICE

	# The tracker's own default is a file store in its store_directory; this is the same files, written behind the frame.
	var store_dir := progress_dir if progress_dir != "" else FcAwardStore.suite_directory
	achievements.store = FcAwardStore.new(store_dir if store_dir != "" else achievements.store_directory)

	add_child(achievements)

	var awards_started := achievements.start()

	if not awards_started.ok:
		return awards_started.wrap("Fatal Contact achievement tracker could not start")

	achievements.unlocked.connect(_on_unlocked)

	# The differencer. `stats` is assigned rather than looked up, because this node
	# owns both and a registry lookup would find whichever tracker was registered last
	# in a process running two games — which is exactly the deployment shape this
	# family builds for.
	link = GSAchievementStatsLink.new()
	link.name = "StatsLink"
	link.tracker = achievements
	link.stats = stats
	add_child(link)

	var linked := link.start()

	if not linked.ok:
		return linked.wrap("The stats-to-achievements link could not start")

	# After the link, whose own handler has by then written the lifetime value.
	stats.recorded.connect(_on_stat_recorded)

	return _build_boards()


## The kill feed over the tracker: session keys, bots by id, map and mode on every event; held counters from gs-stats 2.
func _build_kill_feed() -> void:
	_kill_feed = GSStatsEventFeed.new(stats)
	_kill_feed.key_of = func(id: Variant) -> StringName: return StringName(_key_of(int(id)))
	_kill_feed.is_bot = func(id: Variant) -> bool: return int(id) >= BOT_SESSION_BASE
	# By name: an older GameSpice Stats (before level 2) has no batched feed and must still parse.
	held_stats = GSAddonApi.build_level("gs_stats") >= 2
	if held_stats:
		_kill_feed.set(&"batched", true)
	_kill_feed.extra = func() -> Dictionary: return {
		"map": String(_game.map.id) if _game != null and _game.map != null else "",
		"mode": String(_game.mode.id) if _game != null and _game.mode != null else "",
	}


func _build_boards() -> GSResult:
	boards = GSLeaderboardManager.new()
	boards.name = "Boards"
	boards.report_to_backbone = report_to_backbone
	boards.report_interval = report_interval
	if boards_config == null:
		boards_config = GSBoardsConfig.for_game("arena")
		var layered := boards_config.load_layered(BOARDS_CONFIG_PATH)
		if not layered.ok:
			GSLog.warn(CHANNEL, "the boards configuration is not usable, using memory", {
				"why": str(layered.error),
			})
			boards_config = GSBoardsConfig.for_game("arena")
	boards.backend = boards_config.backend
	add_child(boards)

	for board in FcBoards.definitions():
		var defined := boards.define(board)

		if not defined.ok:
			return defined.wrap("A leaderboard definition was refused")

	return GSResult.success(null)


# --- Players ---------------------------------------------------------------

## Starts counting for a player. Idempotent.
##
## [b]A coroutine, because an achievement store may be remote.[/b]
## [method GSAchievementTracker.begin] awaits its store, and its own note says why:
## the interesting stores are a shared database behind a community's four servers, not
## a file. A caller that does not want to wait may drop the await — nothing below
## depends on the load having finished, and the reason is worth stating because it is
## not obvious: readings that arrive during the load are still counted. gs-stats
## records them regardless, [GSAchievementStatsLink] declines to file them while the
## tracker has no such player AND declines to move its baseline, so the first delta
## after the load carries everything that happened during it.
##
## What must NOT be dropped is the await on the tracker's own call. An un-awaited
## GDScript coroutine returns at its first suspension, so assigning its value to a
## typed variable is a runtime error rather than a compile one — the shape this
## family's notes call out under the fan-out trap.
func begin(player_id: int, display_name: String = "") -> void:
	if not _attached:
		return

	if player_id >= BOT_SESSION_BASE:
		return

	var key := _key_of(player_id)

	# Before the session's first flush, or the flushed figures would count twice (stored and session).
	if stats.store != null:
		var loaded: GSResult = await rank.load_baseline(stats.store, player_id)
		if not loaded.ok:
			GSLog.debug(CHANNEL, "lifetime baseline could not be loaded; ranking on the session", {
				"player": key, "why": loaded.error.message
			})
		if not _attached:
			return

	stats.begin(StringName(key), display_name)

	_playtime[player_id] = 0.0
	if _goals.on(_playtime):
		_goals.set_played(player_id, 0.0)
	set_process(true)
	_round_kills[player_id] = 0

	var began: GSResult = await achievements.begin(key)

	# The challenge bar from the first frame, not from the first kill.
	if began.ok:
		refresh_challenge(player_id)

	if not began.ok:
		# Not fatal, and deliberately not silent. A store that cannot be read means a
		# player plays with no achievements rather than not playing, which is the same
		# call `FcGame.apply_loadout` makes about a loadout store.
		GSLog.warn(CHANNEL, "achievement progress could not be loaded", {
			"player": key, "why": began.error.message
		})


## Stops counting, files the session onto the boards, and forgets the baselines.
##
## [b]The boards are written here rather than per kill.[/b] A board submission reads
## the store, compares, writes and re-sorts; doing that six times per kill on a
## sixteen-player server is a sort per kill per board for a number that only matters
## when somebody looks at it. A session is the natural unit — it is also when a
## player's totals stop moving.
func leave(player_id: int) -> void:
	if not _attached or player_id >= BOT_SESSION_BASE:
		return

	var key := _key_of(player_id)

	_flush_playtime(player_id, true)

	var values := stats.end(StringName(key))

	if values != null and _game != null:
		# Not awaited: a remote board must not hold up the disconnect, and the cleanup
		# below needs nothing from it. The name is read here, before any suspension.
		FcBoards.submit_session(
			boards,
			_game.mode.id if _game.mode != null else &"ffa",
			StringName(key),
			_name_of(player_id),
			values
		)

	# Without this the link holds one baseline row per stat per player who has ever
	# connected, for as long as the server is up. Its own documentation says so.
	link.forget(key)
	rank.forget(player_id)

	_goals.leave(player_id)
	_playtime.erase(player_id)
	_round_kills.erase(player_id)
	_keys.erase(player_id)
	_ids.erase(key)
	stats_keys.forget(player_id)

	# Last, because it is the only part that may suspend. Everything above has to have
	# happened by the time this function yields: a caller that drops the await — the
	# module does, on a disconnect — must not be able to observe a player who is half
	# gone, still accruing playtime against a session that has already been filed.
	var ended: GSResult = await achievements.end(key)

	if not ended.ok:
		GSLog.debug(CHANNEL, "achievement progress could not be saved", {
			"player": key, "why": ended.error.message
		})


## Records one reading against a player. The single door into gs-stats.
func record(player_id: int, stat_id: StringName, value: float = 1.0) -> void:
	if not _attached or player_id >= BOT_SESSION_BASE:
		return

	stats.record(StringName(_key_of(player_id)), stat_id, value)
	refresh_challenge(player_id)


## The achievement [param player_id] is nearest to, as the HUD's challenge bar: an index into
## [method FcAwards.catalogue] and how far along it they are, or -1 when there is none.
##
## [b]Chosen, not configured:[/b] the locked, unhidden achievement with one counting rule that
## the player has the most of, by fraction. The video's "Get 30 sniper kills (11/30)" is what
## a player should be one push from, and that is whichever goal they are already closest to.
static func challenge_for(catalogue: GSAchievementCatalogue, progress: GSAchievementProgress) -> Array:
	var best := -1
	var best_fraction := -1.0
	var best_value := 0

	for i in catalogue.achievements.size():
		var a: GSAchievement = catalogue.achievements[i]

		if a.hidden or a.secret or a.requirements.size() != 1 or progress.is_unlocked(a.id):
			continue

		var rule: GSAchievementRule = a.requirements[0]

		if rule.op != GSAchievementRule.Op.AT_LEAST or rule.value <= 1.0:
			continue

		var held := progress.value_of(rule.stat)
		var fraction := held / rule.value

		if fraction < 1.0 and fraction > best_fraction:
			best = i
			best_fraction = fraction
			best_value = int(held)

	return [best, best_value]


func refresh_challenge(player_id: int) -> void:
	var player: Object = _game.player_for(player_id) if _game != null else null

	if player == null or achievements == null:
		return

	var progress := achievements.progress_of(_key_of(player_id))

	if progress == null:
		return

	if _goals.on(_playtime):
		var goal := _goals.nearest(player_id, achievements.catalogue, progress)
		player.set("challenge", goal.x)
		player.set("challenge_value", goal.y)
		return

	var picked := challenge_for(achievements.catalogue, progress)
	player.set("challenge", int(picked[0]))
	player.set("challenge_value", int(picked[1]))


## A player's session values, for a HUD or a console command.
func session_values(player_id: int) -> GSStatsValues:
	if not _attached:
		return GSStatsValues.new()

	return stats.session_values(StringName(_key_of(player_id)))


## Lifetime achievement points, for a scoreboard column.
func points_of(player_id: int) -> int:
	if not _attached:
		return 0

	return achievements.points_of(_key_of(player_id))


# --- Time ------------------------------------------------------------------

## Playtime, accumulated as a float and filed as whole seconds.
##
## [constant FcStats.PLAYTIME_SEC] is a COUNTER, and a counter fed 0.0166 sixty
## times a second is a counter whose total is a sum of rounding errors by the end of a
## map. The remainder is carried rather than dropped, so a player who joins and leaves
## repeatedly is not quietly credited less time than they played.
func _ready() -> void:
	set_process(false)


func _process(delta: float) -> void:
	if not _attached or _playtime.is_empty():
		set_process(false)
		return

	if _goals.on(_playtime):
		for id in _goals.tick(delta):
			_flush_playtime(id, false)
		return

	for id in _playtime.keys():
		_playtime[id] = float(_playtime[id]) + delta

		if float(_playtime[id]) >= 1.0:
			_flush_playtime(int(id), false)


func _flush_playtime(player_id: int, all_of_it: bool) -> void:
	var native := _goals.on(_playtime)
	var held := _goals.played(player_id) if native else float(_playtime.get(player_id, 0.0))

	if held <= 0.0:
		return

	var whole := floorf(held) if not all_of_it else roundf(held)

	if whole <= 0.0:
		return

	record(player_id, FcStats.PLAYTIME_SEC, whole)
	if native:
		_goals.set_played(player_id, held - whole)
	else:
		_playtime[player_id] = held - whole


# --- Events ----------------------------------------------------------------

func _on_killed(entry: GSKillFeed.Entry) -> void:
	var victim := entry.victim_key.to_int()

	if entry.victim_key != "":
		record(victim, FcStats.DEATHS)

		if entry.suicide:
			record(victim, FcStats.SUICIDES)

		# A death ends a streak, and the streak that mattered is the one the feed
		# entry carries — it is read off the scoreboard at the moment of the kill,
		# which is after the increment and before any reset.
		_round_kills[victim] = _round_kills.get(victim, 0)

	if entry.killer_key == "" or entry.suicide:
		return

	var killer := entry.killer_key.to_int()

	_report_kill(killer, victim, entry)
	points.award_kill(killer, victim, Time.get_ticks_msec() / 1000.0, entry.headshot, false, entry.streak)
	record(killer, FcStats.KILLS)
	_update_rank(killer, victim)

	if entry.headshot:
		record(killer, FcStats.HEADSHOTS)

	if entry.team_kill:
		record(killer, FcStats.TEAM_KILLS)

	# BEST, not COUNTER: `record` merges through the stat's own kind, so filing the
	# running streak on every kill leaves the highest one. Filing a delta here would
	# be a sum of every streak the player ever had.
	record(killer, FcStats.BEST_STREAK, float(entry.streak))

	_round_kills[killer] = int(_round_kills.get(killer, 0)) + 1


## Moves the Elo ratings, or republishes the weighted score of both players from their stored baseline plus this session.
func _update_rank(killer: int, victim: int) -> void:
	if rank.mode == GSStatsRank.MODE_ELO:
		var _moved := rank.duel(killer, victim)
		return
	for who in [killer, victim]:
		if not _attached or int(who) >= BOT_SESSION_BASE:
			continue
		var _s := rank.publish_lifetime(who, stats.session_values(StringName(_key_of(int(who)))), stats.schema)


## Files the killer/victim pair for the site's "vs" table; the shape and name rules are gs-stats'.
func _report_kill(killer: int, victim: int, entry: GSKillFeed.Entry) -> void:
	if not _attached or _kill_feed == null or victim <= 0:
		return
	_kill_feed.report_kill(killer, victim, String(entry.cause), {
		"killer_name": entry.killer_name, "victim_name": entry.victim_name, "headshot": entry.headshot,
	})


func _on_shot_resolved(shot: GSShot) -> void:
	var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	_shot_resolved(shot)
	if t_lap != 0: FcFrameProbe.lap(&"st_prog_shot", t_lap)


func _shot_resolved(shot: GSShot) -> void:
	if shot == null or _game == null or _game.player_for(shot.attacker) == null:
		return

	# One shot is one shot, whatever it fired. A shotgun's nine pellets are nine
	# damage events and one trigger pull, and counting the damage events instead is
	# what makes an accuracy figure that says a shotgun player is nine times as
	# accurate as a rifle player.
	record(shot.attacker, FcStats.SHOTS_FIRED)

	if shot.hit_anyone():
		record(shot.attacker, FcStats.SHOTS_HIT)
	var _filed := GSStatsDamage.report_shot_outcome(_kill_feed, shot)

	# Walls the round crossed, for the site's Penetration cost panel; the shape is gs-stats'.
	if _kill_feed != null:
		var _walls := GSStatsDamage.report_shot(_kill_feed, shot)


func _on_damage_applied(damage: GSDamage) -> void:
	var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	_damage_applied(damage)
	if t_lap != 0: FcFrameProbe.lap(&"st_prog_dmg", t_lap)


func _damage_applied(damage: GSDamage) -> void:
	if damage.health_lost <= 0.0 or _game == null:
		return

	# Players only. gs-combat carries entity ids and a game may register anything
	# with it; filing a stat against a monster's id gives it a session, a lifetime
	# progress row and, when it disconnects — which it never does — a leaderboard
	# entry. The check is `player_for`, not an id range, so it is right for whatever
	# else gets registered next.
	if _game.player_for(damage.victim) != null:
		record(damage.victim, FcStats.DAMAGE_TAKEN, damage.health_lost)

	# Self damage is not damage dealt. Rocket jumping would otherwise be the fastest
	# way onto the damage board, which is a board about fighting people.
	if damage.attacker == damage.victim or _game.player_for(damage.attacker) == null:
		return

	record(damage.attacker, FcStats.DAMAGE_DEALT, damage.health_lost)
	var _filed := GSStatsDamage.report(_kill_feed, damage)
	points.note_damage(damage.attacker, damage.victim, damage.health_lost, Time.get_ticks_msec() / 1000.0)


func _on_round_started(_round_number: int) -> void:
	for id in _round_kills.keys():
		_round_kills[id] = 0


func _on_round_ended(
	_round_number: int, winner: int, _outcome: GSMatchRules.Outcome
) -> void:
	if _game == null:
		return

	for id in _round_kills.keys():
		var player_id := int(id)

		record(player_id, FcStats.ROUNDS_PLAYED)
		record(player_id, FcStats.BEST_ROUND_KILLS, float(_round_kills[id]))

		if _won(player_id, winner):
			record(player_id, FcStats.ROUNDS_WON)

		_round_kills[id] = 0


func _on_match_ended(winner: int, _outcome: GSMatchRules.Outcome) -> void:
	for id in _round_kills.keys():
		var player_id := int(id)

		record(player_id, FcStats.MATCHES_PLAYED)

		if _won(player_id, winner):
			record(player_id, FcStats.MATCHES_WON)

	# End of a match is the other moment a player's totals stop moving, and a server
	# that runs for a week would otherwise only ever write a board when somebody left.
	_publish_all()


## Whether [param player_id] is on the winning side of [param winner].
##
## [b]`winner` means two different things and the mode decides which.[/b] In a team
## mode it is a team number; in a free-for-all gs-match has no teams and it is 0,
## which is not a player id — so the winner of a free-for-all round is read off the
## scoreboard instead. Treating 0 as a team in a free-for-all credits nobody, which
## looks exactly like a game where nobody ever wins.
func _won(player_id: int, winner: int) -> bool:
	if _game == null or _game.match_node == null:
		return false

	if _game.mode != null and _game.mode.is_team_mode():
		return winner != 0 and _game.team_of(player_id) == winner

	var leader: GSPlayerScore = _game.match_node.scoreboard.leader()
	return leader != null and leader.key == str(player_id)


func _on_stat_recorded(player: StringName, stat: StringName, _value: float) -> void:
	var id: int = _ids.get(String(player), 0)
	if id != 0:
		_goals.wrote(id, stat)


func _on_unlocked(player: String, achievement: GSAchievement) -> void:
	_goals.earned(_id_from_key(player), achievement.id)
	award_unlocked.emit(_id_from_key(player), achievement)

	GSLog.info(CHANNEL, "achievement unlocked", {
		"player": player, "id": String(achievement.id), "points": achievement.points
	})


func _publish_all() -> void:
	if _game == null:
		return

	var mode_id: StringName = _game.mode.id if _game.mode != null else &"ffa"

	for id in _playtime.keys():
		var player_id := int(id)
		var key := StringName(_key_of(player_id))

		FcBoards.submit_session(
			boards, mode_id, key, _name_of(player_id), stats.session_values(key)
		)


func _name_of(player_id: int) -> String:
	if _game == null:
		return str(player_id)

	var player: FcPlayer = _game.player_for(player_id)
	return player.display_name if player != null else str(player_id)


## The key [param player_id]'s numbers are filed under, resolved once per stay.
func _key_of(player_id: int) -> String:
	if _keys.has(player_id):
		return _keys[player_id]
	var session: Variant = session_fn.call(player_id) if session_fn.is_valid() else null
	var key := String(stats_keys.key_for(session)) if session is GSClientSession else FcLoadoutIdentity.seat_key(player_id)
	_keys[player_id] = key
	_ids[key] = player_id
	return key


## The player a key belongs to, or 0 for one nobody seated holds.
func _id_from_key(key: String) -> int:
	if _ids.has(key):
		return _ids[key]
	var cut := key.rfind("-")
	return key.substr(cut + 1).to_int() if key.begins_with("arena-player-") else 0

func describe() -> Dictionary:
	return {
		"attached": _attached,
		"tracking": _playtime.size(),
		"stats": stats.describe() if stats != null else {},
		"achievements": achievements.describe() if achievements != null else {},
		"boards": boards.describe() if boards != null else {},
	}

func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("progress  %d tracked" % _playtime.size())
	if stats != null:
		out.append_array(stats.describe_lines())
	if achievements != null:
		out.append_array(achievements.describe_lines())
	if boards != null:
		out.append_array(boards.describe_lines())
	return out
