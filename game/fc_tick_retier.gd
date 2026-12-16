extends RefCounted

const FcGame := preload("fc_game.gd")
const FcModule := preload("fc_module.gd")
const FcBots := preload("fc_bots.gd")

## Re-evaluates a solo server's tick rate while it runs. [b]Why it exists.[/b] `solo_tick_tiers` was read once as the sim host booted ("bots=3" picked 66 Hz); raising the bots to 64 or changing the map never re-tiered, so 64 bots ran at 66 Hz instead of 33,
## a tick cost 14.5 ms and frames ran 240 ms (3.4-5 fps).
## [b]What re-tiers.[/b] With `sv_retier_ladder` (default 66,44,33,22) the measured p95 tick cost alone (see [method step]); with it empty the player count (bots and humans) moving into another tier of `solo_tick_tiers`, and ticks that cost more than their length for `sv_retier_over_sec` seconds (one tier down until the player count changes again).
## [b]How a rate is applied.[/b] The engine's rate, every player's ([method FcGame.set_tick_rate]), gs-net's config and clock (snapshot rate kept an exact divisor), the lag-comp rings (per-tick, so emptied), bullet mirrors and the bots' think period (same thinks a second).
## Match, effects, objectives, drops and horde count ticks and cached the old rate when they were built, so by default (`sv_retier_reload` 1) the current map is rebuilt through [method FcGame.change_map], which is the one path that builds them all at the new rate;
## a re-tier restarts the match. Every client is then sent HELLO, which they adopt hot.
## Everything is a cvar and 0 turns each off: `sv_retier` 0 never re-tiers, `sv_retier_min_sec` 0 has no wait, `sv_retier_over_sec` 0 never steps down for load.

const CHANNEL := "arena.retier"
## Ticks kept for the cost percentile (about 15 s at 66 Hz, 46 s at 22 Hz).
const RING := 1024

## Cvar `sv_retier`: 1 = re-tier by player count; 0 = the rate chosen at boot stays.
static var enabled := true
## Cvar `sv_retier_min_sec`: least seconds between two re-tiers, so a bot count that wobbles on a tier's edge does not rebuild the map each time. 0 = no wait.
static var min_sec := 20.0
## Cvar `sv_retier_over_sec`: seconds ticks must cost more than their length before stepping one tier down. 0 = never for load.
static var over_sec := 10.0
## Cvar `sv_retier_reload`: 1 = rebuild the current map so every tick-counted system takes the new rate (restarts the match); 0 = only the cheap hot parts change, and the systems built earlier keep counting at the old rate.
static var rebuild_map := true

## Cvar `sv_retier_ladder`: the rates the server may run, highest first (default "66,44,33,22"). It picks the highest whose measured tick cost (at [member quantile]) times 1/`sv_retier_headroom` fits the tick's length. "" = no ladder, `solo_tick_tiers` and the mean-cost step-down only.
static var ladder := "66,44,33,22"
## Cvar `sv_retier_headroom`: the share of a tick's length its tick cost may use on a ladder rung (0.85 = 15% to spare, which is what keeps a slow tick from stretching the next ones and hit reg's timing).
static var headroom := 0.85
## Cvar `sv_retier_quantile`: which share of recent tick costs the ladder judges (0.5 = the median). Measured on cp-orange-x3 the cost per second is the same at every rate (6.7 ms x 66 Hz = 19.9 ms x 22 Hz), so a lower rung does not shed load, and the slow tail (p95 23 ms at 66 Hz, 49 ms at 22 Hz) is the same spikes at any rate: judging p95 stepped 32 bots down to 22 Hz for nothing.
static var quantile := 0.5
## Cvar `sv_retier_up_sec`: seconds a higher rung must fit before the rate steps up to it. 0 = never steps up.
static var up_sec := 30.0
## Cvar `sv_retier_retry_sec`: seconds after a step down for load before a higher rung is tried again (each change rebuilds the map). 0 = never held.
static var retry_sec := 120.0

var _since := 1.0e9
var _over_for := 0.0
var _up_for := 0.0
var _ceiling := 0
var _ceiling_age := 0.0
var _players := -1
var rate_now := 0
var _ring := PackedInt32Array()
var _ring_at := 0
var _ring_n := 0
var _rungs: Array[int] = []
var _rungs_spec := "\u0001"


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


## Records one tick's cost in microseconds (the ring is preallocated; nothing is allocated here).
func note_usec(usec: int) -> void:
	if _ring.size() != RING:
		_ring.resize(RING)
	_ring[_ring_at] = usec
	_ring_at = (_ring_at + 1) % RING
	if _ring_n < RING:
		_ring_n += 1


## The [member quantile] tick cost in seconds since the rate last changed, or -1.0 until [param current] rate has had 4 s of ticks.
func cost_sec(current: int) -> float:
	if _ring_n < 4 * maxi(current, 1) or _ring_n < 16:
		return -1.0
	var window := _ring.slice(0, _ring_n)  # perf-lint: allow alloc once a second
	window.sort()
	return float(window[mini(int(float(_ring_n) * quantile), _ring_n - 1)]) * 0.000001


## The ladder's rates, highest first, only those the game can run ([param spec] parsed once per change).
func rungs(spec: String) -> Array[int]:
	if spec != _rungs_spec:
		_rungs_spec = spec
		_rungs = []
		for part in spec.split(",", false):  # perf-lint: allow alloc parsed only when the cvar changes
			var r := part.to_int()
			if r >= FcGame.MIN_TICK_RATE and r <= FcGame.MAX_TICK_RATE and not _rungs.has(r):
				_rungs.append(r)
		_rungs.sort()
		_rungs.reverse()
	return _rungs


## Whether a tick of [param cost] seconds (at [member quantile]) fits rate [param rate] with [member headroom] to spare.
static func fits(cost: float, rate: int) -> bool:
	return cost <= headroom / float(maxi(rate, 1))


## One step of the driver: [param players] now, whether ticks [param over_budget] their length for [param dt] seconds. Returns the rate to move to, or 0 to stay.
func step(spec: String, players: int, current: int, default_rate: int, over_budget: bool, dt: float, cost: float = -1.0) -> int:
	_since += dt
	_ceiling_age += dt
	if players != _players:
		_players = players
		_ceiling = 0
		_over_for = 0.0
		_up_for = 0.0
	var rungs_now := rungs(ladder)
	if not rungs_now.is_empty() and cost >= 0.0:
		over_budget = not fits(cost, current)
	if over_sec > 0.0 and over_budget:
		_over_for += dt
	else:
		_over_for = 0.0
	if not enabled or (min_sec > 0.0 and _since < min_sec):
		return 0
	if rungs_now.is_empty():
		return _step_tiers(spec, players, current, default_rate)
	# The table is not consulted: a rate chosen without a measured cost is a guess (65 players asked for 22 Hz and ran at 60% of its budget).
	if cost < 0.0:
		return 0
	if over_sec > 0.0 and _over_for >= over_sec:
		_over_for = 0.0
		var target := 0
		for r in rungs_now:
			if r < current:
				target = r
				if fits(cost, r):
					break
		if target > 0:
			_ceiling = target
			_ceiling_age = 0.0
			return target
		return 0
	if _ceiling > 0 and retry_sec > 0.0 and _ceiling_age >= retry_sec:
		_ceiling = 0
	var best := 0
	for r in rungs_now:
		if r > current and fits(cost, r) and (_ceiling == 0 or retry_sec <= 0.0 or r <= _ceiling):
			best = r
			break
	if best > 0 and up_sec > 0.0 and not over_budget:
		_up_for += dt
		if _up_for >= up_sec:
			_up_for = 0.0
			return best
	else:
		_up_for = 0.0
	return 0


## The table-only step (`sv_retier_ladder` empty): the rate the table names for the players, one tier down while ticks stay over their length.
func _step_tiers(spec: String, players: int, current: int, default_rate: int) -> int:
	var want := tier_rate(spec, players, default_rate)
	if over_sec > 0.0 and _over_for >= over_sec:
		var lower := lower_rate(spec, current)
		if lower < current:
			_ceiling = lower
		_over_for = 0.0
	if _ceiling > 0:
		want = mini(want, _ceiling)
	if want == current or want < FcGame.MIN_TICK_RATE:
		return 0
	return want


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
	game.apply_native_unlag()
	if game.bullet_mirrors != null:
		game.bullet_mirrors.tick_rate = rate
	var net: GSNetManager = module.net if module != null else null
	if net != null and net.config != null:
		net.config.tick_rate = rate
		net.config.snapshot_rate = FcGame.snapshot_rate_for(rate, module.snapshot_target())
		if net.clock != null:
			net.clock.tick_rate = rate
	if rebuild_map and game.map != null and game.match_node != null:
		var res := game.change_map(game.map)
		if not res.ok:
			GSLog.error(CHANNEL, "re-tier rebuild failed: %s" % str(res))
	if module != null and module.bridge != null and net != null:
		for peer in net.peers():
			module.bridge.send_hello(peer)
	rate_now = rate
	_since = 0.0
	_over_for = 0.0
	_up_for = 0.0
	_ring_n = 0
	_ring_at = 0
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
