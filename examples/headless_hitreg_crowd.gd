extends "bot_map_base.gd"

const FcPlayer := preload("../game/fc_player.gd")
const FcFrameProbe := preload("../game/fc_frame_probe.gd")

## Hit registration with a crowd: the same shots at roaming bots at 4 and at 32 bots must register alike, and no server tick may spike. One player
## stands still and fires hitscan shots at the nearest bot he can see, aimed where that bot WAS 3, 9 and 20 ticks ago (what a lagging shooter's screen
## showed), resolved through the server's rewind as FcGame.tick resolves a fired weapon.

const HUMAN := 100
const LAGS: Array[float] = [3.0, 9.0, 20.0]
const SHOT_EVERY := 6
const FAR := 70.0
const MIN_SHOTS := 8
const HITCH_MS := 60.0
const SMALL := 4
const WARM_WINDOW := 20
const WARM_STEADY := 0.25

var _ran := 0
var _checks := 0
var _entered := 0


func _title() -> String:
	return "game-fatal-contact hit registration with a crowd of bots"


func _default_maps() -> Array[StringName]:
	return [&"dm_atrium", &"crackhouse", &"cp-orange-x3", &"welometomexicov6", &"gg-garage", &"dm-scarletdevilmansion"]


static func limit(name: String, fallback: float) -> float:
	var text := OS.get_environment(name)
	return text.to_float() if text.is_valid_float() else fallback


func _run() -> void:
	print(_title())
	var maps: Array[StringName] = []
	for a in OS.get_cmdline_user_args():
		if a != "--all":
			maps.append(StringName(a))
	if maps.is_empty():
		maps = _default_maps()
	var crowd := int(limit("FC_HITREG_BOTS", 32.0))
	for id in maps:
		if FcMap.by_id(id) == null:
			print("skip %s: not linked" % id)
			continue
		_entered += 1
		var small := await _measure(id, SMALL)
		var big := await _measure(id, crowd)
		_ran += 1
		_judge(id, small, big, crowd)
	# Let the last released world free its bodies, areas and nav workers before the exit leak check.
	for _i in 10:
		await get_tree().physics_frame
	_report_sections(_entered, _ran, _entered, _checks)


func _ck(ok: bool, what: String, detail := "") -> void:
	_checks += 1
	_check(ok, what, detail)


## Fidelity, tick costs and rewind counts of [param bots] bots on map [param id].
func _measure(id: StringName, bots: int) -> Dictionary:
	var started := Time.get_ticks_usec()
	var game := await _boot_map(id, bots, HUMAN)
	var out := {"id": id, "bots": bots, "ok": game != null}
	if game == null:
		return out
	out["setup_ms"] = (Time.get_ticks_usec() - started) / 1000.0
	var minds := _make_minds(bots)
	var human: FcPlayer = game.player_for(HUMAN)
	var refused := _count_refusals(game)
	var seconds := limit("FC_HITREG_SECONDS", 20.0)
	var period := 1000.0 / float(TICK_RATE)
	var history := {}
	var costs: Array[float] = []
	var worst := 0.0
	var worst_at := 0.0
	var landed := 0
	var shots := 0
	var hidden := 0
	var hidden_landed := 0
	var ring_off := 0
	var misses := PackedInt32Array([0, 0, 0, 0])
	var tick := 1000
	tick = await _warm_up(game, bots, minds, tick)
	FcFrameProbe.slow_tick_usec = 1
	FcFrameProbe.fine = true
	FcFrameProbe.set_interval(1.0e9)
	var think_usec := 0
	for i in int(seconds * TICK_RATE):
		FcFrameProbe.tick_begin()
		var t0 := Time.get_ticks_usec()
		var commands := {}
		for b in bots:
			var bp := game.player_for(b + 1)
			if bp != null:
				commands[b + 1] = FcBots.think(game, bp, minds[b + 1], tick, float(TICK_RATE))
		var t1 := Time.get_ticks_usec()
		think_usec += t1 - t0
		game.tick(commands)
		var t2 := Time.get_ticks_usec()
		var cost := (t2 - t0) / 1000.0
		if cost > HITCH_MS:
			_print_hitch(id, bots, i, tick, t0, t1, t2)
		tick += 1
		costs.append(cost)
		if cost > worst:
			worst = cost
			worst_at = float(i) / TICK_RATE
		_record_history(game, bots, history)
		if i > 2 * TICK_RATE and i % SHOT_EVERY == 0 and human != null and human.is_alive():
			var r := _shot_probe(game, human, bots, history, i)
			shots += r[0]
			landed += r[1]
			if r[0] > 0:
				hidden += r[2]
				hidden_landed += r[1] if r[2] > 0 else 0
				ring_off += r[3]
				misses[r[4]] += 1
		if i % 16 == 0:
			await get_tree().physics_frame
	_cost_stats(out, costs, period)
	print(_cost_line(id, bots, costs.size(), think_usec))
	FcFrameProbe.set_interval(0.0)
	out["worst"] = worst
	out["worst_at"] = worst_at
	out["shots"] = shots
	out["landed"] = landed
	out["fidelity"] = float(landed) / float(maxi(shots, 1))
	out["hidden"] = hidden
	out["ring_off"] = ring_off
	out["seen_fidelity"] = float(landed - hidden_landed) / float(maxi(shots - hidden, 1))
	out["rewinds"] = game.shot_rewind_counts.duplicate()
	print("HITREG_PROBE map=%s bots=%d setup_ms=%.0f tick_ms p50=%.2f p99=%.2f worst=%.1f at %.1fs over_period=%d shots=%d landed=%d fidelity=%.3f hidden=%d (%d landed) ring_off=%d seen_fidelity=%.3f misses short/other/passed=%d/%d/%d refused=%d rewinds=%s" % [
		id, bots, out["setup_ms"], out["p50"], out["p99"], worst, worst_at, out["over_tick"], shots, landed, out["fidelity"],
		hidden, hidden_landed, ring_off, out["seen_fidelity"], misses[1], misses[2], misses[3], refused[0], out["rewinds"]])
	await _release(game)
	return out


## Lifts the human's shot limit to 1000/s (as headless_hitbox) and counts what it still refuses, in the one entry.
## The limiter counts per wall-clock second (60 by default) and 4 bots run ticks about 10x real time, so it refused
## two probe shots in three, which showed up as rewind misses (fc-4-bot-rewind-1).
## Runs unmeasured ticks until the tick cost has settled (the median of two consecutive [constant WARM_WINDOW]-tick windows within
## [constant WARM_STEADY] of each other), at most FC_HITREG_WARM_MAX seconds (default 6; 0 = no warm-up). Caches, nav workers and a box
## still busy with its neighbours make the first seconds slower than the steady state this suite judges; waiting on the state, not widening
## the limit, keeps the p99 check meaning the same thing on a loaded box. Returns the next tick number.
func _warm_up(game: FcGame, bots: int, minds: Dictionary, tick: int) -> int:
	var budget := int(limit("FC_HITREG_WARM_MAX", 6.0) * TICK_RATE)
	var window: Array[float] = []
	var last := -1.0
	var used := 0
	while used < budget:
		var t0 := Time.get_ticks_usec()
		var commands := {}
		for b in bots:
			var bp := game.player_for(b + 1)
			if bp != null:
				commands[b + 1] = FcBots.think(game, bp, minds[b + 1], tick, float(TICK_RATE))
		game.tick(commands)
		window.append((Time.get_ticks_usec() - t0) / 1000.0)
		tick += 1
		used += 1
		if used % 16 == 0:
			await get_tree().physics_frame
		if window.size() >= WARM_WINDOW:
			window.sort()
			var median := window[window.size() / 2]
			window.clear()
			if last >= 0.0 and absf(median - last) <= WARM_STEADY * last:
				break
			last = median
	print("HITREG_WARM bots=%d ticks=%d settled=%s" % [bots, used, str(used < budget)])
	return tick


func _count_refusals(game: FcGame) -> PackedInt32Array:
	game.combat.config.shots_per_second = 1000.0
	var refused := PackedInt32Array([0])
	game.combat.shot_refused.connect(func(shot: GSShot, _why: String) -> void:
		if shot.attacker == HUMAN:
			refused[0] += 1)
	return refused


## The tick costs' p50 and p99 (ms) and how many went over [param period], into [param out]; sorts [param costs].
func _cost_stats(out: Dictionary, costs: Array[float], period: float) -> void:
	costs.sort()
	out["p50"] = costs[costs.size() / 2]
	out["p99"] = costs[int(costs.size() * 0.99)]
	out["over_tick"] = costs.filter(func(c: float) -> bool: return c > period).size()
	out["period"] = period


## `HITREG_COST`: where a tick went on average, bot think (inline here) first, then the top probe sections in ms/tick.
static func _cost_line(id: StringName, bots: int, ticks: int, think_usec: int) -> String:
	var n := float(maxi(ticks, 1))
	var rows: Array = []
	var sections := FcFrameProbe.sections()
	for key: StringName in sections:
		var row: PackedInt64Array = sections[key]
		rows.append([row[0] / 1000.0 / n, String(key), row[2] / 1000.0])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var parts := PackedStringArray()
	for r: Array in rows.slice(0, 14):
		parts.append("%s %.2f (max %.1f)" % [r[1], r[0], r[2]])
	return "HITREG_COST map=%s bots=%d think %.2f | %s" % [id, bots, think_usec / 1000.0 / n, ", ".join(parts)]


func _print_hitch(id: StringName, bots: int, i: int, tick: int, t0: int, t1: int, t2: int) -> void:
	print("HITREG_HITCH map=%s bots=%d i=%d think_ms=%.1f tick_ms=%.1f nodes=%d objects=%d orphans=%d static_mb=%.0f phys_objs=%d" % [
		id, bots, i, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0,
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
		int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))])
	print("HITREG_SPANS " + FcFrameProbe.slow_tick_line(tick, t2 - t0, 8, ""))


func _record_history(game: FcGame, bots: int, history: Dictionary) -> void:
	for b in bots + 1:
		var pid := HUMAN if b == bots else b + 1
		var p: FcPlayer = game.player_for(pid)
		if p == null:
			continue
		game.combat.health_of(pid).health = 1.0e7
		var h: Array = history.get(pid, [])
		h.append(p.global_position + Vector3.UP * FcBots.chest_height())
		if h.size() > 64:
			h.pop_front()
		history[pid] = h


## One lagged shot at the nearest bot; returns [shots taken, shots landed].
func _shot_probe(game: FcGame, human: FcPlayer, bots: int, history: Dictionary, i: int) -> Array:
	var lag: float = LAGS[(i / SHOT_EVERY) % LAGS.size()]
	var target := _nearest(game, human, bots)
	if target <= 0:
		return [0, 0]
	var h: Array = history[target]
	var back := int(floor(lag))
	if h.size() <= back + 1:
		return [0, 0]
	var now_at: Vector3 = h[h.size() - 1]
	var then: Vector3 = (h[h.size() - 1 - back] as Vector3).lerp(h[h.size() - 2 - back], lag - float(back))
	if not _hits(game, human, target, now_at, 0.0):
		return [0, 0]
	var shot := _shoot(game, human, then, lag)
	var landed := 1 if _damaged(shot, target) else 0
	# Where the ring stood the target against where it was: off by more than a centimetre is the rewind's own miss.
	var ring: Variant = game.unlag_position_at(target, float(game._tick) - lag)
	var ring_off := 1 if ring == null or ((ring as Vector3) + Vector3.UP * FcBots.chest_height()).distance_to(then) > 0.01 else 0
	return [1, landed, 1 if _hidden(game, human, then) else 0, ring_off, _miss_kind(shot, landed, then)]


## Why a rewound shot missed: 0 it landed, 1 it stopped short of the target, 2 it hurt somebody else, 3 it passed where the target stood.
static func _miss_kind(shot: GSShot, landed: int, then: Vector3) -> int:
	if landed > 0:
		return 0
	if not shot.damages.is_empty():
		return 2
	for at in shot.impacts:
		if shot.origin.distance_to(at) < shot.origin.distance_to(then) - 0.5:
			return 1
	return 3


## Whether world geometry stands between [param human]'s muzzle and [param at]: a place the shooter could not have
## seen then, as he stands still and the target has moved out from behind a wall since.
func _hidden(game: FcGame, human: FcPlayer, at: Vector3) -> bool:
	var trace: GSTrace = game.combat.trace
	if trace == null:
		return false
	var origin := human.muzzle_position()
	var reach := origin.distance_to(at) - 0.5
	return reach > 0.0 and trace.ray(origin, (at - origin).normalized(), reach).ok()


func _nearest(game: FcGame, human: FcPlayer, bots: int) -> int:
	var best := FAR
	var found := 0
	for b in bots:
		var p: FcPlayer = game.player_for(b + 1)
		if p == null or not p.is_alive():
			continue
		var d := p.global_position.distance_to(human.global_position)
		if d < best:
			best = d
			found = b + 1
	return found


## Whether a shot from [param human] aimed at [param at], rewound [param lag] ticks, damages [param target].
func _hits(game: FcGame, human: FcPlayer, target: int, at: Vector3, lag: float) -> bool:
	return _damaged(_shoot(game, human, at, lag), target)


static func _damaged(shot: GSShot, target: int) -> bool:
	for d in shot.damages:
		if d.victim == target:
			return true
	return false


## A one-pellet shot from [param human] at [param at], resolved [param lag] ticks back.
func _shoot(game: FcGame, human: FcPlayer, at: Vector3, lag: float) -> GSShot:
	var shot := GSShot.make(&"hitreg_crowd", HUMAN, game._tick, 0)
	shot.origin = human.muzzle_position()
	shot.direction = (at - shot.origin).normalized()
	shot.pellets = [shot.direction]
	shot.pellet_count = 1
	shot.damage = 1.0
	shot.max_range = 200.0
	shot.damage_type = GSDamageType.new()
	game._unlag_shooter = HUMAN
	game._resolve_shot(shot, float(game._tick) - lag)
	return shot


func _judge(id: StringName, small: Dictionary, big: Dictionary, crowd: int) -> void:
	if not small["ok"] or not big["ok"]:
		return
	var spike := limit("FC_HITREG_SPIKE_MS", 100.0)
	var p99_ticks := limit("FC_HITREG_P99_TICKS", 3.0)
	var floor_fid := limit("FC_HITREG_MIN_FIDELITY", 0.9)
	var max_drop := limit("FC_HITREG_MAX_DROP", 0.05)
	# Judged on the clear shots: a shot with the map between the muzzle and the rewound target ([method _hidden]) is
	# stopped by the wall, which is the right answer, not a lost registration. How many such shots a run fires depends on
	# where the bots wandered, so counting them failed crackhouse at 11 of 12 (its one shot was a hidden one, seen 1.000).
	var clear_big := int(big["shots"]) - int(big["hidden"])
	var clear_small := int(small["shots"]) - int(small["hidden"])
	_ck(clear_big >= MIN_SHOTS, "%s: %d bots give a measurable number of shots" % [id, crowd], "%d clear shots" % clear_big)
	if floor_fid > 0.0:
		_ck(big["seen_fidelity"] >= floor_fid, "%s: rewound shots land with %d bots" % [id, crowd], "%.3f of %d clear shots (%d of %d in all)" % [big["seen_fidelity"], clear_big, big["landed"], big["shots"]])
	if max_drop > 0.0 and clear_small >= MIN_SHOTS:
		_ck(big["seen_fidelity"] >= small["seen_fidelity"] - max_drop, "%s: %d bots do not register worse than %d" % [id, crowd, SMALL], "%.3f against %.3f on clear shots" % [big["seen_fidelity"], small["seen_fidelity"]])
	# Hard failures since they passed on every map (nightly fc-make-headless-1); FC_HITREG_SPIKE_MS / FC_HITREG_P99_TICKS of 0 turn them off.
	if spike > 0.0:
		_ck(big["worst"] <= spike, "%s: no tick over %.0f ms with %d bots" % [id, spike, crowd], "worst %.1f ms at %.1f s" % [big["worst"], big["worst_at"]])
	if p99_ticks > 0.0:
		_ck(big["p99"] <= p99_ticks * big["period"], "%s: p99 tick within %.1f tick lengths with %d bots" % [id, p99_ticks, crowd], "%.2f ms against %.2f" % [big["p99"], p99_ticks * big["period"]])
	_ck(int(big["rewinds"].get(&"unrecorded", 0)) <= int(0.05 * float(maxi(big["shots"], 1)) * 2.0 + 2.0), "%s: the rewind finds the ring entries" % id, str(big["rewinds"]))

