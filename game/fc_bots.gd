extends "fc_bot_steer.gd"

## What a bot does with a tick, as the same two commands a client sends: gs-bot's brain,
## fed from this game. One brain for every bot Fatal Contact has, solo and on a server.
##
## [b]Commands, not a second simulation.[/b] A bot is an [FcPlayer] like anybody else and
## moves through the same controller, shoots through the same arsenal and is hit by the same
## lag-compensated trace; all this decides is what it would have pressed. That keeps a bot
## from ever doing something a player could not -- no walking through walls, no shot the
## arsenal would refuse -- and keeps the tick order exactly what it is for people.
##
## [b]Solo used to be a test fixture.[/b] The offline client drove its bots with the
## `headless_match` aimbot: face the nearest player through any wall, hold the trigger under
## 40 m, no reaction and no aim error. A first play test on Windows died twelve times in ninety
## seconds to it, killed from 30 to 40 m within a second, while the brain a server ran (sight,
## reaction, aim error, range, strafing) was never met by anybody playing solo. Both now ask
## [GSBotBrain], so `bot_difficulty` means the same thing in both.
##
## [b]What the brain is told[/b] ([World], a [GSBotWorld]): every player as a
## [GSBotContact], the combat trace's line of sight, the map's spawns as places to roam, a
## route between them over the horde's navigation graph (built-in maps; an imported map has
## none, and is walked straight), how fast the held weapon's projectile flies (so a rocket
## is led), a sound for every shot fired (from [signal FcPlayer.used]) and who hit whom
## (from [signal FcGame.hit_confirmed]). Nothing else, so it cannot see through a wall.
##
## [b]A grenade is four commands, not a button.[/b] Fatal Contact has no throw key: a frag is slot 5,
## drawn, held to cook and released. When the brain says [member GSBotIntent.throw], [Mind]
## switches to the throwable, holds the trigger for [constant COOK_SEC], lets go along the
## view the brain chose, and switches back to what it held -- the same presses a person makes.
##
## [b]Deterministic per bot[/b]: the brain's randomness is seeded from the bot's id, and its
## clock is the game's tick, so two runs of the same inputs play the same bots. Not on an
## imported map, whose routes start when its background bake lands ([method World._nav_for_map]).
##
## [b]Ramps are ridden.[/b] On a combat surf map with a surf cache the routes cross ride edges
## between the platforms and walk through the map's teleports, and a bot whose route reaches a
## ride hands its legs to the surf pilot until it lands, aiming and shooting as before
## ([code]fc_surf.gd[/code], loaded only on a shell with gs-bot 4 and
## gs-player-controller 3).


const FcBotCoast := preload("fc_bot_coast.gd")
const FcBotThreads := preload("fc_bot_threads.gd")


## The world on [param game], made the first time a bot asks.
static func world_for(game: Object) -> World:
	if game.has_meta(WORLD_META):
		var held: Variant = game.get_meta(WORLD_META)
		if held is World:
			return held
	var made := World.new(game)
	game.set_meta(WORLD_META, made)
	return made


## Ticks between thinks that give [param hz] thinks a second at [param tick_rate] (never under 1).
static func every_for_hz(hz: float, tick_rate: int) -> int:
	return maxi(1, roundi(float(tick_rate) / maxf(hz, 0.001)))


## [move, fire] for [param bot] this tick.
static func think(game: Object, bot: FcPlayer, mind: Mind, tick: int, tick_rate: float) -> Array[Object]:
	if game == null or bot == null:
		return [GSFpsCommand.new(), GSWeaponCommand.new()]
	var bots: Array[FcPlayer] = [bot]
	var minds: Array[Mind] = [mind]
	var made: Array[Object] = []
	made.assign(FcBotThreads.think_all(game, bots, minds, tick, tick_rate)[0])
	return made


## Still commands for [param mind]: a bot gs-sim could not press for, or one waiting for its brain.
static func stand(mind: Mind) -> Array[Object]:
	var made := _out_pair(mind)
	_clear(made[0], made[1])
	return made


## [method _tick_world], for FcBotCoast's begin pass.
static func world_this_tick(game: Object, tick: int) -> World:
	return _tick_world(game, tick)


## The game's world, the think rate and the world's knobs, once a tick however many bots ask (31 calls a tick at 32
## bots were 31 meta lookups, player counts and tier tests); a tick below 0 or another game sets them again.
static func _tick_world(game: Object, tick: int) -> World:
	if tick >= 0 and tick == _begun_tick and _begun_game == game.get_instance_id() and _begun_world != null:
		var held: World = _begun_world.get_ref()
		if held != null:
			return held
	var world := world_for(game)
	# Counted once a tick for every bot (player_ids is a new array each call).
	var players := world.player_count(tick)
	_every = think_every if think_every > 0 else (2 if players > AUTO_STAGGER_ABOVE else 1)
	_tier_on = tiers.applies(players)
	world.sight_far = sight_far_now()
	world.sight_far_reuse = sight_far_reuse
	world.scan_every = scan_every_for(players)
	world.pair_sight = pair_sight
	world.sight_grid = sight_grid
	world.tiers = tiers
	_begun_tick = tick
	_begun_game = game.get_instance_id()
	_begun_world = weakref(world)
	return world

static var _begun_tick: int = -1
static var _begun_game: int = 0
## Weak: a static World would outlive its game and be freed in script teardown at exit (headless_net aborted, 134).
static var _begun_world: WeakRef = null


## Whether any bot may coast at all (think rates above 1 or think tiers on).
static func coasting_on() -> bool:
	return _every > 1 or _tier_on


## The setup of a bot that does not coast this tick: the world refreshed, the brain made or kept, and
## [member Mind.t_me] and [member Mind.t_world] set (an empty array), or still commands while no brain slot is free.
static func think_setup(game: Object, bot: FcPlayer, mind: Mind, tick: int, tick_rate: float, world: World) -> Array[Object]:
	var idle := setup_brain(game, bot, mind, tick, tick_rate, world)
	if not idle.is_empty():
		return idle
	var fine := FcFrameProbe.fine
	var t_setup := Time.get_ticks_usec() if fine else 0
	setup_rest(world, bot, mind)
	if fine:
		FcFrameProbe.lap(&"bt_setup", t_setup)
	return _PENDING


## [method think_setup] after [method setup_brain], for one bot: its objective, then [method setup_view].
static func setup_rest(world: World, bot: FcPlayer, mind: Mind) -> void:
	world.plan_epoch += 1
	setup_objective(world, bot, mind, world.contact(bot.player_id).team)
	setup_view(world, bot, mind)


## [method think_setup]'s view and teleport test, for a bot whose objective is set.
static func setup_view(world: World, bot: FcPlayer, mind: Mind) -> void:
	var me := world.contact(bot.player_id)
	# The body's view carries last tick's recoil correction; the brain steers from the view it meant, or it would walk
	# the correction back out (smoothing and the turn limit) and the bullets drift off again.
	if mind.recoil_comp != Vector2.ZERO and bot.controller != null:
		me.view_yaw = bot.controller.state.yaw + mind.recoil_comp.x
		me.view_pitch = bot.controller.state.pitch + mind.recoil_comp.y
		var t := world.table()
		var row := t.row_of(bot.player_id) if t != null else -1
		if row >= 0:
			t.floats[row * GSBotContactTable.FLOATS + 2] = me.view_yaw
			t.floats[row * GSBotContactTable.FLOATS + 3] = me.view_pitch
	# A teleport carries the bot further in a tick than anything walks or flies, and its route was
	# laid from where it stood: walked on, the old corners lead it off the pad it landed on. The
	# brain is told as it is when a ride ends, and plans from here (a ride the pilot has is not cut).
	setup_done(world, mind, me, mind.ride == null and mind.last_position != Vector3.INF \
			and me.position.distance_to(mind.last_position) > TELEPORT_JUMP)


## The first half of [method think_setup], in the order bots are set up (brain slots are dealt in it): the world refreshed and
## the brain made or kept; an empty array, or still commands while no brain slot is free.
static func setup_brain(game: Object, bot: FcPlayer, mind: Mind, tick: int, tick_rate: float, world: World) -> Array[Object]:
	var idle := brain_ready(game, bot, mind, tick, tick_rate, world)
	if idle.is_empty():
		setup_kept(world, bot, mind)
	return idle


## [method setup_brain]'s steps that repeat every tick: the brain in [member World.brains] and its settings synced.
static func setup_kept(world: World, bot: FcPlayer, mind: Mind) -> void:
	world.brains[bot.player_id] = mind.brain
	if mind.settings != null:
		var _resynced := mind.settings.sync()


## The game's settings for [param world]'s brains; a base not the last one seen starts a new [member World.plan_gen].
static func settings_base(world: World, game: Object) -> GSBotSettings:
	var base := GSBotSettings.of(game)
	if base != world.plan_base:
		world.plan_base = base
		_plan_gens += 1
		world.plan_gen = _plan_gens
	return base


## [method setup_brain] without [method setup_kept]: the world refreshed and the brain made unless kept; an empty array, or
## still commands while no brain slot is free.
static func brain_ready(game: Object, bot: FcPlayer, mind: Mind, tick: int, tick_rate: float, world: World) -> Array[Object]:
	var t_refresh := Time.get_ticks_usec()
	world.refresh(tick, tick_rate)
	FcFrameProbe.add(&"bot_refresh", t_refresh)
	var t_setup := Time.get_ticks_usec() if FcFrameProbe.fine else 0

	var pool := world.personas_for(personas_mode)
	if t_setup != 0: t_setup = FcFrameProbe.lap(&"bt_personas", t_setup)
	# A brain a caller made itself (persona_epoch -1) is never replaced.
	if mind.brain != null and mind.persona_epoch >= 0 and mind.persona_epoch != world.persona_epoch:
		mind.brain = null
	if mind.brain == null:
		if not _take_brain_slot(world, tick):
			if t_setup != 0: FcFrameProbe.lap(&"bt_setup", t_setup)
			return stand(mind)
		var t_new := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		var bot_seed := mind.seed if mind.seed != 0 else bot.player_id
		var base := settings_base(world, game)
		mind.settings_gen = world.plan_gen
		mind.persona = world.deal_persona(pool, bot.player_id) if pool != null else null
		mind.settings = GSBotSettings.derived(base, mind.persona, bot_seed) if mind.persona != null else null
		mind.persona_bias = mind.persona.role_bias() if mind.persona != null else Vector3.ZERO
		mind.persona_epoch = world.persona_epoch
		mind.brain = GSBotBrain.new(bot_seed, mind.settings if mind.settings != null else base)
		# The bot's trick gates follow the motor: 1.18 times the minimum, as the old 6.5 was of 5.5.
		var body_tunables: GSFpsTunables = bot.controller.tunables if bot.controller != null else null
		if body_tunables != null:
			mind.brain.tricks.slide_speed = body_tunables.slide_min_speed * 1.18
			mind.brain.tricks.wall_run_speed = body_tunables.wall_run_min_speed * 1.17
		if t_new != 0: FcFrameProbe.lap(&"bt_brain_new", t_new)
	if t_setup != 0: FcFrameProbe.lap(&"bt_setup", t_setup)
	return _PENDING


## A team job in a flag mode for the bot on [param team], kept until the bot changes team (assign is a lookup after the first);
## the persona's lean puts holders on defence and hunters on attack.
static func setup_objective(world: World, bot: FcPlayer, mind: Mind, team: int) -> void:
	if world.objective != null and world.objective.active and team > 0:
		var _role := world.objective.assign(bot.player_id, team, mind.brain.settings.profile, mind.persona_bias)


## The last of [method think_setup]: [param me], the bot's view, and whether it [param teleported] handed to the brain's tick.
static func setup_done(world: World, mind: Mind, me: GSBotContact, teleported: bool) -> void:
	mind.teleported = teleported
	if teleported:
		mind.brain.ride_ended(true)
	mind.last_position = me.position
	mind.t_me = me
	mind.t_world = world


## A full server's bots all join on one tick, and 31 brains built together were about 12 ms of tick 1 (bt_brain_new).
## Past brains_per_tick this tick the bot stands still (false) and is built on a later one.
static func _take_brain_slot(world: World, tick: int) -> bool:
	if world.brains_tick != tick:
		world.brains_tick = tick
		world.brains_made = 0
	if brains_per_tick > 0 and world.brains_made >= brains_per_tick:
		return false
	world.brains_made += 1
	return true


## Whether the bot fights a person (a bot fighting a bot does not count).
static func engaged_person(world: World, intent: GSBotIntent) -> bool:
	return intent.target_id >= 0 and not world.brains.has(intent.target_id)


## Idle: no target, or dead; a seen idle bot thins to tiers.idle_view_every.
static func idle_intent(intent: GSBotIntent) -> bool:
	return intent.target_id < 0


## The buttons a tiered coast repeats.
static func held_moves() -> int:
	return _COAST_MOVE


static func held_fires() -> int:
	return _COAST_FIRE


## [param mind]'s own command pair (see [method _out_pair]).
static func pair_of(mind: Mind) -> Array[Object]:
	return _out_pair(mind)


## Off only for tests that measure the bots without the correction (headless_bot_hitreg).
static var recoil_compensation := true

## bot_brains_per_tick: brains built on one tick at most; a bot past it stands still until a later tick builds its own. 0 = no limit.
static var brains_per_tick := 4
## The last [member World.plan_gen] dealt (see [method settings_base]).
static var _plan_gens := 0

## bot_recoil_control: the share of the recoil a bot pulls its aim back against, 0..1; below 0 (the default, -1)
## by difficulty from [constant RECOIL_CONTROL]. A whole share made every bot's burst a laser no person matches.
static var recoil_control := -1.0
## Weapon id -> recoil seed, for [method _recoil_seed].
static var _recoil_seeds: Dictionary = {}
## [method recoil_row]'s row, rewritten each call (a packed array, so a caller's copy is its own).
static var _recoil_buf := PackedFloat64Array()
## [method think_setup]'s answer for a bot whose brain thinks this tick: no commands yet.
const _PENDING: Array[Object] = []
## The recoil keys gs-weapon's recoil rules keep in a weapon behaviour's state.
const _RECOIL_TICK := &"recoil_tick"
const _RECOIL_N := &"recoil_n"
const _RECOIL_AX := &"recoil_ax"
const _RECOIL_AY := &"recoil_ay"
const RECOIL_CONTROL := {"easy": 0.3, "medium": 0.55, "hard": 0.75, "nightmare": 0.9}


## The share of the recoil [param mind]'s bot pulls back against.
static func recoil_share(mind: Mind) -> float:
	if recoil_control >= 0.0:
		return clampf(recoil_control, 0.0, 1.0)
	var preset := GSBotProfile.DEFAULT_PRESET
	if mind != null and mind.brain != null and mind.brain.settings != null and mind.brain.settings.profile != null:
		preset = mind.brain.settings.profile.preset_name
	return float(RECOIL_CONTROL.get(preset, RECOIL_CONTROL[GSBotProfile.DEFAULT_PRESET]))


## The numbers gs-sim works [param bot]'s next recoil from, with [param taken] the share kept, in gs-sim's
## [code]recoil_preview[/code] row order (see [method FcBotCoast.begin_all]); empty with recoil patterns off.
static func recoil_row(bot: FcPlayer, taken: float) -> PackedFloat64Array:
	var rr := GSWeaponRecoilRules.of(bot.arsenal)
	var slot: GSWeaponSlot = bot.arsenal.current()
	if rr == null or slot == null or slot.behaviour == null or slot.behaviour.def == null:
		return PackedFloat64Array()
	var b := slot.behaviour.def.tuning as GSWeaponBallistics
	if b == null:
		return PackedFloat64Array()
	var state := slot.behaviour.state as Dictionary
	var r := _recoil_buf
	r.resize(18)
	r[0] = rr.reset
	r[1] = b.recoil_recovery
	r[2] = rr.recovery
	r[3] = b.recoil_build
	r[4] = rr.build
	r[5] = b.recoil_build_max
	r[6] = b.recoil_pitch
	r[7] = rr.vertical
	r[8] = b.recoil_yaw
	r[9] = rr.horizontal
	r[10] = b.recoil_camera if b.recoil_camera >= 0.0 else rr.punch
	r[11] = rr.follow
	r[12] = _recoil_seed(b, slot.behaviour.def.id)
	r[13] = int(state.get(_RECOIL_TICK, -1000000))
	r[14] = int(state.get(_RECOIL_N, 0))
	r[15] = float(state.get(_RECOIL_AX, 0.0))
	r[16] = float(state.get(_RECOIL_AY, 0.0))
	r[17] = taken
	_recoil_buf = r
	return r


## [method GSWeaponRecoilRules.seed_for], with the hash of a weapon id kept: it is worked from the id's bytes on every
## call, and a coasting bot asks for it each tick it holds the trigger.
static func _recoil_seed(b: GSWeaponBallistics, id: StringName) -> int:
	if b.recoil_seed != 0:
		return b.recoil_seed
	var cached: Variant = _recoil_seeds.get(id)
	if cached == null:
		cached = GSWeaponRecoilRules.seed_for(b, id)
		_recoil_seeds[id] = cached
	return cached


## The pair [param mind]'s bot hands out this tick: its own, overwritten every tick
## (the commands' four fields each are all the pair carries; a consumer copies what it keeps).
static func _out_pair(mind: Mind) -> Array[Object]:
	if mind.out.is_empty():
		mind.out = [GSFpsCommand.new(), GSWeaponCommand.new()]
	return mind.out


## [param move] and [param fire] as new commands are.
static func _clear(move: GSFpsCommand, fire: GSWeaponCommand) -> void:
	move.move = Vector2.ZERO
	move.yaw = 0.0
	move.pitch = 0.0
	move.buttons = 0
	fire.slot = 0
	fire.buttons = 0
	fire.yaw = 0.0
	fire.pitch = 0.0


## Forgets a bot that left, so its brain is not told about hits any more.
static func forget(game: Object, id: int) -> void:
	if game != null and game.has_meta(WORLD_META):
		var held: Variant = game.get_meta(WORLD_META)
		if held is World:
			(held as World).brains.erase(id)
			(held as World).plan_epoch += 1
			(held as World)._loadouts.erase(id)
			(held as World).woken.erase(id)
			if (held as World).objective != null:
				(held as World).objective.release(id)
			if (held as World)._personas != null:
				(held as World)._personas.release(StringName(str(id)))
