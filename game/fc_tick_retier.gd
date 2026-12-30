extends RefCounted

const FcGame := preload("fc_game.gd")
const FcModule := preload("fc_module.gd")
const FcTickRescale := preload("fc_tick_rescale.gd")
const FcBots := preload("fc_bots.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## Re-evaluates a solo server's tick rate while it runs. [b]Why it exists.[/b] `solo_tick_tiers` was read once as the sim host booted ("bots=3" picked
## 66 Hz); raising the bots to 64 or changing the map never re-tiered, so 64 bots ran at 66 Hz instead of 33, a tick cost 14.5 ms and frames ran 240
## ms (3.4-5 fps).

const CHANNEL := "arena.retier"
## Cvar `sv_retier`: 1 = re-tier by player count; 0 = the rate chosen at boot stays.
static var enabled := true
## Cvar `sv_retier_min_sec`: least seconds between two re-tiers, so a bot count that wobbles on a tier's edge does not re-tier each time. 0 = no wait.
static var min_sec := 20.0
## Cvar `sv_retier_over_sec`: seconds ticks must cost more than their length before stepping one tier down. 0 = never for load.
static var over_sec := 10.0

## Cvar `sv_retier_ladder`: the rates the server may run, highest first (default "66,44,33,22"). It picks the highest whose measured tick cost (at [member quantile]) times 1/`sv_retier_headroom` fits the tick's length. "" = no ladder, `solo_tick_tiers` and the mean-cost step-down only.
static var ladder := "66,44,33,22"
## Cvar `sv_retier_headroom`: the share of a tick's length its tick cost may use on a ladder rung (0.85 = 15% to spare, which is what keeps a slow tick from stretching the next ones and hit reg's timing).
static var headroom := 0.85
## Cvar `sv_retier_quantile`: which share of recent tick costs the ladder judges (0.5 = the median). Measured on cp-orange-x3 the cost per second is the same at every rate (6.7 ms x 66 Hz = 19.9 ms x 22 Hz), so a lower rung does not shed load, and the slow tail (p95 23 ms at 66 Hz, 49 ms at 22 Hz) is the same spikes at any rate: judging p95 stepped 32 bots down to 22 Hz for nothing.
static var quantile := 0.5
## Cvar `sv_retier_up_sec`: seconds a higher rung must fit before the rate steps up to it. 0 = never steps up.
static var up_sec := 30.0
## Cvar `sv_retier_retry_sec`: seconds after a step down for load before a higher rung is tried again; the wait doubles with each further step down at the same player count, so a steady server settles. 0 = never held.
static var retry_sec := 120.0

## The rate chosen on the start menu; re-tiering steps down from it and back, never above. 0 = no limit.
var cap := 0

var rate_now := 0
## The cost ring, the holds and the choice (gs-sim); one per server.
var _native: Object = FcSideLoops.make_native(&"GSSimFcRetier", &"step")


## The rate `spec` names for [param players], [param default_rate] when it is off or names a rate the game cannot run. Silent, unlike [method FcSimServer.solo_tick_rate].
static func tier_rate(spec: String, players: int, default_rate: int) -> int:
	var tiers := GSTickTiers.parse(spec)
	if tiers.error != "" or tiers.is_off():
		return default_rate
	var rate := tiers.rate_for(players, default_rate)
	return rate if rate >= FcGame.MIN_TICK_RATE and rate <= FcGame.MAX_TICK_RATE else default_rate


## The next lower rate the table names under [param current], or [param current] when there is none.
static func lower_rate(spec: String, current: int) -> int:
	var tiers := GSTickTiers.parse(spec)
	if tiers.error != "" or tiers.is_off():
		return current
	var best := 0
	var rates: Array[int] = [tiers.fallback]
	for row: Array in tiers.tiers:
		rates.append(int(row[1]))
	for r in rates:
		if r < current and r >= FcGame.MIN_TICK_RATE and r > best:
			best = r
	return best if best > 0 else current


# native-twin: GSSimFcRetier.note_usec
## Records one tick's cost in microseconds.
func note_usec(usec: int) -> void:
	_native.note_usec(usec)


# native-twin: GSSimFcRetier.cost_sec
## The [member quantile] tick cost in seconds since the rate last changed, or -1.0 until [param current] rate has had 4 s of ticks.
func cost_sec(current: int) -> float:
	return _native.cost_sec(current, quantile)


# native-twin: GSSimFcRetier.note_map
## Forgets what the last map cost when [param map_id] (the map's instance id) is a new one.
func note_map(map_id: int) -> void:
	_native.note_map(map_id)


# native-twin: GSSimFcRetier.step
## One step of the driver: [param players] now, whether ticks [param over_budget] their length for [param dt] seconds. Returns the rate to move to, or 0 to stay.
func step(spec: String, players: int, current: int, default_rate: int, over_budget: bool, dt: float, cost: float = -1.0) -> int:
	return _native.step(self, spec, PackedFloat64Array([players, current, default_rate, 1.0 if over_budget else 0.0, dt, cost]))


## Moves the running server to [param rate]. [param module] is the loaded FcModule (net, bridge). Returns false when nothing was applied.
func apply(game: FcGame, module: FcModule, rate: int) -> bool:
	if game == null or rate == game.tick_rate or rate < FcGame.MIN_TICK_RATE or rate > FcGame.MAX_TICK_RATE:
		return false
	var old := game.tick_rate
	# The bots keep their thinks a second: 33 Hz of thinking was every 2nd tick at 66 and is every tick at 33.
	var hz := float(old) / float(maxi(FcBots.think_every, 1)) if FcBots.think_every > 0 else 0.0
	game.set_tick_rate(rate)
	Engine.physics_ticks_per_second = rate
	if hz > 0.0:
		FcBots.think_every = FcBots.every_for_hz(hz, rate)
	# The rewind history stays: it is kept by tick number, which a re-tier does not change. Emptied here, every shot aimed at a tick
	# before the change was traced against targets where they stand now.
	if game.bullet_mirrors != null:
		game.bullet_mirrors.tick_rate = rate
	var net: GSNetManager = module.net if module != null else null
	if net != null and net.config != null:
		net.config.tick_rate = rate
		net.config.snapshot_rate = FcGame.snapshot_rate_for(rate, module.snapshot_target())
		if net.clock != null:
			net.clock.tick_rate = rate
	# Everything else that counts in ticks is moved in place: a change never restarts the round.
	FcTickRescale.apply(game, old, rate, module.bridge if module != null else null)
	if module != null and module.bridge != null and net != null:
		for peer in net.peers():
			module.bridge.send_hello(peer)
		# The map's movers send their state in ticks: again, right after the HELLO that says how long those are now. The native look
		# for changed layers does not see a rate change.
		module.bridge.on_layers_changed()
	# `sv_tickrate` reads the rate the server runs, so typing the old number after a re-tier is a change.
	if module != null and module.server != null:
		module.server.config.tickrate = rate
		var cvar: GSConVar = module.console.find_cvar("sv_tickrate")
		if cvar != null:
			cvar.force_set(str(rate))
	rate_now = rate
	_native.moved(true)
	GSLog.info(CHANNEL, "tick rate %d -> %d Hz (%d players)" % [old, rate, game.player_ids().size()])
	print("SIM_HOST retier %d -> %d Hz for %d players" % [old, rate, game.player_ids().size()])  # check-logging: allow print (the SIM_HOST lines are the bench output perf_bench and soak read)
	return true


## Holds the server's bot quota at [param bots] (it trims or tops up to the quota, so a count set any other way is undone within a second).
static func fix_bot_quota(module: FcModule, bots: int) -> void:
	var quota: GSBotQuota = module.get("_bot_quota")  # perf-lint: allow dynamic_call once at boot
	if quota != null and quota.mode_cvar != null:
		quota.mode_cvar.force_set("fixed")
		quota.quota_cvar.force_set(str(bots))  # perf-lint: allow string_build once at boot
		quota.empty_cvar.force_set("1")


## Adds bots until there are [param total] (bench only: `--sim_grow_bots`).
static func grow_bots(module: FcModule, game: FcGame, total: int) -> void:
	if module == null or game == null:
		return
	var quota: GSBotQuota = module.get("_bot_quota")  # perf-lint: allow dynamic_call bench-only, once
	if quota != null and quota.quota_cvar != null:
		quota.quota_cvar.force_set(str(total))  # perf-lint: allow string_build bench-only, once
	var have := game.player_ids().size()
	for i in maxi(0, total - have):
		var _id: int = module.bridge.add_bot("Bot %d" % (have + i + 1))  # perf-lint: allow string_build bench-only one-off growth
	print("SIM_HOST grew to %d bots" % game.player_ids().size())  # perf-lint: allow string_build once per bench run  # check-logging: allow print (the SIM_HOST lines are the bench output perf_bench and soak read)
