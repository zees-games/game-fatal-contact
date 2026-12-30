extends "fc_net_bridge_players.gd"

const FcTickRescale := preload("fc_tick_rescale.gd")

## The bridge's world events, score mirroring and a hitscan rewind's per-target pieces. Split out of fc_net_bridge_link.gd for file size.


## The events about the world (bullets, toys, drops, the jail and the rules), split from [method _on_event].
func _on_world_event(event: FcEvent, reader: GSNetReader) -> void:
	match event.kind:
		FcEvents.Kind.BULLET:
			var bullet := FcEvents.read_bullet(reader)
			if bool(bullet["ok"]):
				game.bullet_flights.fly(game, int(bullet["id"]), FcContent.weapon_at(int(bullet["weapon"])),
					bullet["origin"], bullet["velocity"], int(bullet["owner"]))
		FcEvents.Kind.BULLET_END:
			var ended := FcEvents.read_bullet_end(reader)
			if bool(ended["ok"]):
				game.bullet_flights.end(game, int(ended["id"]))
		FcEvents.Kind.TOYS:
			var told := FcEvents.read_toys(reader)
			if bool(told["ok"]):
				_apply_toys(told)
		FcEvents.Kind.DROP:
			var drop := FcEvents.read_drop(reader)
			if bool(drop["ok"]) and game.drops != null:
				game.drops.mirror_drop(
					int(drop["id"]), int(drop["kind"]), drop["at"], drop["from"], int(drop["value"])
				)
		FcEvents.Kind.TAKEN:
			var took := FcEvents.read_taken(reader)
			if bool(took["ok"]) and game.drops != null:
				game.drops.mirror_taken(int(took["id"]), int(took["taker"]))
		FcEvents.Kind.WEAPON_DROP, FcEvents.Kind.WEAPON_SETTLED, FcEvents.Kind.WEAPON_GONE:
			_apply_weapon_drop_event(event.kind, reader)
		FcEvents.Kind.PANE_BROKEN:
			_apply_pane_broken(reader)
		FcEvents.Kind.MORE:
			_apply_more_event(reader)
		FcEvents.Kind.PROP_BROKEN:
			_apply_prop_broken(reader)
		FcEvents.Kind.MAP_STATE:
			var told_state: Variant = null
			if not event.body.is_empty():
				told_state = JSON.parse_string(event.body.get_string_from_utf8())
			if told_state is Dictionary and game != null:
				game.map_held.take(game, told_state)
		FcEvents.Kind.CTF:
			if game != null and game.objectives != null:
				game.objectives.apply_ctf_text(event.body.get_string_from_utf8())
		FcEvents.Kind.TEAM:
			if game != null:
				game.apply_teams_text(event.body.get_string_from_utf8())
		FcEvents.Kind.SCORE:
			var lap := FcFrameProbe.lap_start()
			var told_scores := FcEvents.read_scores(reader)
			if lap != 0: lap = FcFrameProbe.lap(&"e_scores_read", lap)
			if bool(told_scores["ok"]) and game != null:
				_apply_scores(told_scores)
				if lap != 0: lap = FcFrameProbe.lap(&"e_scores_apply", lap)
		FcEvents.Kind.JAIL:
			var told_jail := FcEvents.read_jail(reader)
			if bool(told_jail["ok"]) and game != null:
				game.apply_jail_state(told_jail)
		FcEvents.Kind.RULES:
			var rules := FcEvents.read_rules(reader)
			if bool(rules["ok"]) and game != null:
				_follow_weapon_set(rules["rules"])
				game.set_movement_rules(rules["rules"])
		_:
			pass


## The server's counters over this client's scoreboard, whose records JOIN made with names and nothing else.
## Whole values, not deltas, so a missed event or a round reset is mended by the next one. Only a counter that moved is
## written, and the board says so once a message: a signal per row ranked every player again for every player.
# hot-script: once a SCORE message (every 15 ticks), over records the scoreboard owns
func _apply_scores(told: Dictionary) -> void:
	if game.is_authority or game.match_node == null or game.match_node.scoreboard == null:
		return
	var board: GSScoreboard = game.match_node.scoreboard
	var last: GSPlayerScore = null
	for row: Dictionary in told["rows"]:
		var record := board.find(str(int(row["session_id"])))
		if record == null:
			continue
		last = record
		var kills := int(row["kills"])
		var deaths := int(row["deaths"])
		var assists := int(row["assists"])
		var score := int(row["score"])
		var objectives := int(row["objectives"])
		if record.kills != kills:
			record.kills = kills
		if record.deaths != deaths:
			record.deaths = deaths
		if record.assists != assists:
			record.assists = assists
		if record.score != score:
			record.score = score
		if record.objectives() != objectives:
			record.extra = {&"objectives": objectives} if objectives > 0 else {}
	if last != null:
		board.score_changed.emit(last)
	var teams: Dictionary = told["teams"]
	for team: int in teams:
		board.add_team_score(team, int(teams[team]) - board.team_score(team))
	for team in board.team_scores():
		if not teams.has(team):
			board.add_team_score(int(team), -board.team_score(int(team)))


## How far, in ticks, a shot's view tick may sit outside its bracket and still be blended in it.
const SHOT_BRACKET_SLACK := 0.2
## How far, in ticks, a shot's view tick may sit before its bracket's older end and still be clamped onto it.
const SHOT_STALL_TICKS := 1.0

## The resume ease a firing command says it drew a target off its samples by, when within `sv_shot_ease_max`; a larger one is refused, counted and logged, and the samples stand alone.
func _judged_ease(ease: Vector3, count: bool) -> Vector3:
	if ease == Vector3.ZERO:
		return ease
	if game.shot_ease_max > 0.0 and ease.length() > game.shot_ease_max:
		_count_shot(&"refused_ease", count)
		return Vector3.ZERO
	_count_shot(&"eased", count)
	return ease

## The source for a target's own sample pair [param pair] (absolute ticks), as the client's interpolator drew it at [param view_tick]: between the two, or past the newer by at most `max_extrapolation_sec`, then held there.
func _target_source(pair: Vector2i, view_tick: float, max_span: int, count: bool) -> Array:
	var span := pair.y - pair.x
	if span <= 0 or (max_span > 0 and span > max_span):
		_count_shot(&"refused_span", count)
		return []
	if view_tick < float(pair.x) - SHOT_STALL_TICKS - SHOT_BRACKET_SLACK:
		_count_shot(&"refused_view", count)
		return []
	if view_tick <= float(pair.y) + SHOT_BRACKET_SLACK:
		_count_shot(&"target", count)
		return [&"target", pair.x, pair.y, clampf(view_tick, float(pair.x), float(pair.y))]
	var max_ahead := net.config.max_extrapolation_sec * float(net.config.tick_rate) if net != null and net.config != null else 0.0
	if view_tick - float(pair.y) > max_ahead:
		_count_shot(&"target_held", count)
		return [&"target_held", pair.x, pair.y, float(pair.y)]
	_count_shot(&"target_ahead", count)
	return [&"target_ahead", pair.x, pair.y, view_tick]

## Why the last [method _shot_source] gave the ring (empty when it did not), for [member FcGame.shot_debug]'s line.
var shot_ring_why := ""

func _count_shot(key: StringName, count: bool) -> void:
	if count:
		game.count_shot_rewind(key)


## The client's own tick rate comes from the SERVER, and from nowhere else. [b]This is the largest measured error in this family's history.[/b] Airdrift's client took its rate from `Engine.physics_ticks_per_second`,
## which a browser shell never sets (60 against a 128-tick server): correction rate 0.96, prediction never converging, every replicated time wrong by the ratio of the rates. HELLO always carried the number; nothing read it back.
## All four copies move together, the engine's among them: the fraction a renderer interpolates at is a fraction through a PHYSICS frame, a fraction through a tick only while the two rates agree.
func _adopt_tick_rate(rate: int, snapshot_rate: int = 0) -> void:
	if rate <= 0 or game == null or net == null:
		return

	var old := game.tick_rate
	game.set_tick_rate(rate)
	# About the predicted tick: a client's game never ticks. The kept rollbacks hold old-rate stamps.
	FcTickRescale.apply(game, old, rate, self, _tick)
	game.map_held.release(game)
	if old != rate:
		for behaviour: FcPlayerNet in _behaviours.values():
			behaviour.forget_rollbacks()
	net.config.tick_rate = rate
	# The server's own number when HELLO carried one (sv_snapshot_rate), else derived as before.
	net.config.snapshot_rate = snapshot_rate if snapshot_rate > 0 and snapshot_rate <= rate else FcGame.snapshot_rate_for(rate)
	net.config.interpolation_buffer = FcGame.client_interp_buffer(net.config.snapshot_rate)
	# A copy taken at setup() that writing the config does not touch.
	net.clock.tick_rate = rate
	if game.spectate != null:
		game.spectate.retime()
	# gs-net API 7 has GSNetClock.adopt_tick_rate(), which also raises the engine's step cap to a quarter second of ticks (a client under 16 fps ran fewer ticks than the server at 128 Hz).
	# A shell built before it gets the same rule here, as game-airdrift does; remove this branch when the oldest shell is API 7.
	if GSAddonApi.build_level("gs_net") >= 7:
		GSNetClock.adopt_tick_rate(rate)
	else:
		Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, ceili(0.25 * float(rate)))
		Engine.physics_ticks_per_second = rate


## Puts in play the weapons of the set a RULES message names, before the mode and loadouts it brings are built. The
## packs themselves came first ([constant FcKnifeEvents.More.WEAPON_PACKS]), where a missing one is refused.
func _follow_weapon_set(told: Dictionary) -> void:
	var set_told := FcContent.Roles.WeaponSet.from_rules(told)
	if not set_told.is_empty():
		FcContent.Roles.follow_set(set_told)
