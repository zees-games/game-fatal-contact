extends "fc_bots_world_sight.gd"

const FcContent := preload("fc_content.gd")


const FcPlayer := preload("fc_player.gd")
const FcBotBeat := preload("fc_bot_beat.gd")
const FcBotBrain := preload("fc_bot_brain.gd")
const FcHullGrid := preload("fc_hull_grid.gd")
const FcBotRows := preload("fc_bot_rows.gd")
const FcBotArms := preload("fc_bot_arms.gd")
const FcBotContacts := preload("fc_bot_contacts.gd")
const FcControlPoints := preload("fc_control_points.gd")


## The behaviour of a weapon whose shot flies (a rocket, a bolt); every other one is led as
## hitscan. A path, because the pack names behaviours by path (see [GSWeaponDef]).
const PROJECTILE_BEHAVIOUR := "gs_weapon_projectile.gd"


## How long a bot cooks a grenade before letting go, seconds. Well inside the frag's 3 s fuse.
const COOK_SEC := 0.3
## The KOTH layout's hill (FcObjectives.build), the point the bots' team jobs gather round.
const HILL := &"hill"


## A bot looks at which gun to hold one tick in this many (see `FcBots._choose_gun`).
const GUN_CHECK_EVERY := 8
const FcModern := preload("fc_modern.gd")
## The play style class (gs-bot's [GSBotStyle] table) of each FC weapon id; a pack's other weapons go by their tags
## in [method World._class_of]. Kept to gs-bot's class names, so the shipped table and `bot_style_weights` apply.
const STYLE_CLASS := {
	&"knife": &"melee",
	&"pistol": &"pistol", &"revolver": &"pistol", &"derringer": &"pistol", &"machine_pistol": &"smg",
	&"smg": &"smg", &"carbine": &"rifle", &"rifle": &"rifle", &"bullpup": &"rifle", &"battle_rifle": &"rifle", &"burst_rifle": &"rifle",
	&"shotgun": &"shotgun", &"drum_shotgun": &"shotgun", &"marksman": &"marksman", &"lmg": &"heavy",
	&"sniper": &"sniper", &"minigun": &"heavy", &"launcher": &"launcher", &"quad_launcher": &"launcher",
	&"grenade_launcher": &"launcher", &"beamer": &"heavy", &"charge_rifle": &"sniper",
	&"frag": &"throw", &"sticky": &"throw", &"flash": &"throw", &"smoke": &"throw", &"incendiary": &"throw",
}
## gs-bot API level of [code]GSBotContact.weapon_class[/code] and [code]magazine[/code] (weapon play styles). Below it the
## contact has neither and the bot plays the generic style, so [code]requires.floor.json[/code] keeps gs_bot at 26.
const STYLE_LEVEL := 32
## gs-bot API level of [code]GSBotWorld.prepare_drops[/code] (the drop table built on the main thread before the threaded
## thinks, read there without the lock). Below it the first worker to ask builds it under the lock, as before.
const DROPS_PREP_LEVEL := 59
## gs-bot API level of [code]GSBotObjective.muster[/code] ([code]GSBotMuster[/code]: attackers on a long route gather at a
## staging point first). Below it the attackers go one by one, as before, so [code]requires.floor.json[/code] keeps gs_bot at
## the shell's level rather than this one.
const MUSTER_LEVEL := 63
## Metres inside which a scoped gun gives way to the sidearm.
const GUN_CLOSE := 10.0

## How long a throw may take from the switch to the switch back before it is given up, seconds.
const THROW_GIVE_UP_SEC := 2.5


## Where the world is kept on the game.
const WORLD_META := &"fc_bot_world"




## Height of the eye and of a target's chest above its feet, metres.
const EYE := 1.6
const CHEST := 1.25


## The chest a bot aims at on the avatar body in play: CHEST scaled from the 1.8 m body it was written for.
static func chest_height() -> float:
	return CHEST * FcPlayer.stand_height() / 1.8


## The eye of the avatar body in play.
static func eye_height() -> float:
	return FcPlayer.eye_height()


## One player's rated loadout, kept by [method World._loadout_of] until what the arsenal holds changes: typed fields
## instead of an untyped array, and whether the arsenal has [code]revision()[/code] asked once per arsenal, not per tick.
class LoadoutHeld:
	extends RefCounted
	## Kept by the arsenal's revision (gs-weapon API 51), else by the tick it was rated on.
	var by_revision := false
	## The arsenal [member has_revision] was asked of (its instance id), 0 before the first.
	var arsenal_id: int = 0
	var has_revision := false
	## The revision, or the tick, the loadout was rated at.
	var at: int = 0
	## False until the first loadout is rated, so an empty one is still kept.
	var rated := false
	var loadout: Dictionary = {}  # perf-lint: allow untyped_array GSBotArms.loadout_of returns a plain Dictionary


## One bot's memory between ticks. Kept by the caller, one per bot.
class Mind:
	extends FcBotBeat
	var brain: GSBotBrain = null
	var seed: int = 0
	## The throw in hand: 0 none, then [constant THROW_DRAW], [constant THROW_COOK],
	## [constant THROW_RELEASE], [constant THROW_BACK].
	var throw_stage: int = 0
	## The character dealt to this bot and its own settings derived from the game's, or null with `bot_personas off`.
	var persona: GSBotPersona = null
	var settings: GSBotSettings = null
	var persona_bias: Vector3 = Vector3.ZERO
	## [member World.persona_epoch] when the brain was made: a `bot_personas` change deals again.
	var persona_epoch: int = -1
	## [member World.plan_gen] when [member settings] were derived (their base is that generation's).
	var settings_gen: int = 0
	## The brain and world generation gs-sim's setup plan last planned for (FcBotCoast), and 2 when the
	## settings follow another base than the world's (synced every tick), else 0.
	var plan_brain: GSBotBrain = null
	var plan_gen: int = -1
	var plan_sync: int = 0
	var throw_view: Vector2 = Vector2.ZERO
	var throw_back: int = 0
	var throw_at: int = 0
	var throw_cook_from: int = 0
	## The ride under way (gs-bot's GSBotSurfRide, untyped so an older shell still compiles this), or null.
	var ride: Variant = null
	## Where the bot was last tick, to see a teleport.
	var last_position: Vector3 = Vector3.INF
	## The teleport door a free roamer or a route reached and the tick the walk into it gives up (fc_surf.gd's steer).
	var door: Vector3 = Vector3.INF
	var door_until: int = 0
	## Whether this tick's think saw a teleport: fc_surf.gd's steer takes the ride of the pad it landed on.
	var teleported: bool = false
	var out: Array[Object] = []  # The [move, fire] pair handed out every tick with FcBots.reuse_commands (bot_native_think).
	## Whether nobody was within [member think_near] metres at the last think.
	var far: bool = false
	## Between [method think_begin] and [method think_finish] (see FcBotThreads): the body's contact, the world and what the brain decided.
	var t_me: GSBotContact = null
	var t_world: Object = null
	var t_intent: GSBotIntent = null


## Ticks between rebuilds of a contact's loadout (see [method World._loadout_of]).
const LOADOUT_EVERY := 4


## Think-rate staggering (cvar `bot_think_every`, `bot_think_near`). A bot with no enemy within [member think_near] metres, no target, no ride, no throw, a plain walk and nothing pressed runs its brain one tick in
## [member think_every], offset by its id so the thinkers spread over the ticks, and repeats its last commands in between; 1 turns it off. Far from a fight a brain only picks a waypoint and walks it; the nearby enemy gets every tick.
static var think_every: int = 0
## Players above which `think_every` 0 (auto) staggers by two: up to a 16-player match every bot thinks every tick.
const AUTO_STAGGER_ABOVE := 16
## The stagger in force this tick (1 = none): `think_every`, or what auto picks for the player count.
static var _every: int = 1
static var think_near: float = 30.0
## Sight LOD (cvars `bot_sight_far`, `bot_sight_far_reuse`; gs-bot's GSBotWorld.sight_far): a body farther than this that a
## bot did not see stays unseen for `sight_far_reuse` s before the next ray; never its target, never a "seen". 0 is off; 20 m (A/B on staging02, 31 bots: bot_los -45%, bot_brain -26%).
static var sight_far: float = 20.0
static var sight_far_reuse: float = 0.15
## Perception stride (cvar `bot_scan_budget`, gs-bot 54): a bot with no visible target scans every ceil(players / budget)-th
## think, so sight rays a tick stay near the budget instead of players squared; a bot that sees its target checks every think.
## 0 is off; at or under the budget every bot scans every think.
static var scan_budget: int = 32
## gs-bot level that has GSBotWorld.scan_every.
const SCAN_LEVEL := 54
## 1 when the loaded gs-bot has scan_every, 0 when not; -1 unknown.
static var _scan_known := -1
## Pair sight (cvar `bot_pair_sight`, gs-bot 55): one shared eye-to-eye ray per pair a tick instead of each bot's chest-then-head
## rays (half the rays at 64 bots). Off by default: the shared ray answers some sightlines differently, so bots see and turn on
## other ticks than the script path (headless_bot_seek on dm-morpheus).
static var pair_sight: bool = false
## Sight grid cell in metres (cvar `bot_sight_grid`; gs-bot 55's GSBotWorld.sight_grid): the native scan looks only at bodies in the
## cells within a bot's sight instead of every row of the table. Same answers; 0 is off.
static var sight_grid: float = 16.0
## gs-bot level that has GSBotWorld.pair_sight and sight_grid.
const PAIR_LEVEL := 55
## 1 when the loaded gs-bot has pair_sight, 0 when not; -1 unknown.
static var _pair_known := -1


## The perception stride for [param players]: 1 (scan every think) at or under [member scan_budget] or with it off.
static func scan_every_for(players: int) -> int:
	if scan_budget <= 0 or players <= scan_budget:
		return 1
	return ceili(float(players) / float(scan_budget))


## 1 when a native bot mind (gs_sim's GSSimBotMind) holds sight without the sight LOD (no `sight_cached_far`), 0 when not; -1 unknown.
static var _sight_lod_split := -1


## The sight LOD distance the brains get this tick: [member sight_far], or 0 (off) on a gs_sim whose bot mind has no sight LOD. A brain with a native mind perceives and caches sight there without the LOD, while a brain in script
## (every brain on a worker thread when gs_sim cannot think there, cvar `bot_threads`) holds far bodies unseen: the two would see different bots and play a different match (dm-morpheus at 16 bots, threads 0 vs 4).
static func sight_far_now() -> float:
	if _sight_lod_split < 0:
		_sight_lod_split = 1 if ClassDB.class_exists(&"GSSimBotMind") and not ClassDB.class_has_method(&"GSSimBotMind", &"sight_cached_far") else 0
	if _sight_lod_split == 1 and GSBotAim.native_enabled:
		return 0.0
	return sight_far


## Think-rate tiers (cvars `bot_tier_*`): above [member GSBotThinkTier.above] players a bot that fights a person,
## was hurt by one, is near or in view of one, or is among the nearest to one thinks every tick; the rest every 2-4
## ticks and coast between, fighting included. Server-side commands only: the motor and prediction are untouched.
static var tiers := _make_tiers()
static func _make_tiers() -> GSBotThinkTier:
	var t := GSBotThinkTier.new()
	# A bot fighting a person beyond 25 m and out of every view cone thinks every other tick.
	t.engaged_far_every = 2
	return t


## The fewest ticks between thinks while the tiers are on (cvars `bot_tier_floor`, `bot_tier_floor_engaged`). 1, the default: the tiers alone decide. 3 and 2: a bot the tiers would have think every tick thinks at 22 Hz at 66
## (one fighting a person at 33 Hz) and coasts between with the view carried on; a bot a person hurt still thinks on the next tick. Off by default: the windowed bench gained 2 percent of the tick, inside its noise, and it changes how fast a bot reacts.
static var think_floor: int = 1
static var think_floor_engaged: int = 1


## Bot characters (cvar `bot_personas`): "" deals every persona in `cfg/game/game-fatal-contact/bot/` by weight, so each bot
## gets its own aim and lean to defend, attack or support; "id:weight,..." only those; "off" one shared bot_difficulty.
static var personas_mode: String = ""
const PERSONAS_OFF := "off"


## Whether tiers decide this tick (else the `bot_think_every` stagger does).
static var _tier_on: bool = false
const _COAST_FIRE := GSWeaponCommand.BUTTON_ATTACK | GSWeaponCommand.BUTTON_AIM
const _COAST_MOVE := GSFpsCommand.BUTTON_CROUCH | GSFpsCommand.BUTTON_WALK | GSFpsCommand.BUTTON_SPRINT


## Further than this in one tick is a teleport, metres (a fall at the 3500 u/s limit is under 1).
const TELEPORT_JUMP := 4.0
const THROW_DRAW := 1
const THROW_COOK := 2
const THROW_RELEASE := 3
const THROW_BACK := 4


## What the brain may know of this game.
class World:
	extends SightWorld

	## The game's [member FcGame.clock_shift], read once a tick.
	var clock_shift: float = 0.0
	var tick_rate: float = float(FcContent.TICK_RATE)
	var _loadouts: Dictionary[int, LoadoutHeld] = {}
	## [constant STYLE_CLASS] by weapon definition, so a contact's class is one lookup a tick.
	var _classes: Dictionary[GSWeaponDef, StringName] = {}
	## Whether this build's gs-bot has play styles ([constant STYLE_LEVEL]); asked once per world, not per contact.
	var _styled: bool = GSAddonApi.build_level("gs_bot") >= STYLE_LEVEL
	## Whether this build's gs-bot builds the drop table ahead ([constant DROPS_PREP_LEVEL]); asked once per world.
	var _drops_prep: bool = GSAddonApi.build_level("gs_bot") >= DROPS_PREP_LEVEL
	## Whether this build's gs-bot gathers attackers on a long route ([constant MUSTER_LEVEL]); asked once per world.
	var _musters: bool = GSAddonApi.build_level("gs_bot") >= MUSTER_LEVEL
	var _waypoints_tick: int = -1
	var _waypoints_held := PackedVector3Array()
	var _contacts: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
	## The native sight scan's table of [member _contacts], filled in [method refresh]'s loop (cvar `bot_native_think`).
	var _bot_rows := FcBotRows.new()
	## [method refresh]'s contact build in gs-sim (cvar `bot_native_contacts`); the script loop when it declines.
	var _native_contacts := FcBotContacts.new()
	## The bots' beat state in gs-sim (an FcBotState; untyped, that script preloads this one), or null while script has it.
	var bot_state: RefCounted = null
	## The contacts by id, kept from tick to tick and rewritten whole by [method refresh] (a brain keeps ids, never a contact).
	var _by_id: Dictionary[int, GSBotContact] = {}
	var _players: Dictionary[int, FcPlayer] = {}
	## Weapon ratings (def -> [method GSBotArms.rate]) of this tick: every loadout and drop list rates the same few definitions.
	var _rated: Dictionary[Object, float] = {}  # freed-key: allow weapon definitions are Resources, held by the key
	## The tick [method player_count] counted on, and its count.
	var _count_tick: int = -1
	var _count: int = 0
	## [method GSBotArms.rate] once a tick per definition (over [member _rated]), for every loadout and drop list here.
	var _rater: Callable = Callable()
	## The body tunables of this tick, looked up once for all contacts (the lookup walks every player).
	var _tunables: GSFpsTunables = null
	## Bots a person hurt since their last think: they think next tick whatever their tier.
	var woken: Dictionary[int, bool] = {}
	## [member FcBots.tiers], set by the thinking bot before [method refresh].
	var tiers: GSBotThinkTier = null
	## The personas bots are dealt from ([method personas_for]), the `bot_personas` text it was set for, and a count
	## bumped when that changes so every bot is dealt again.
	var _personas: GSBotPersonaPool = null
	var _personas_text: String = ""
	var persona_epoch: int = 0
	## The tick [member brains_made] counts brains built in ([member FcBots.brains_per_tick]).
	var brains_tick: int = -1
	## Bumped when a brain leaves [member brains] or a role may have changed outside gs-sim's setup plan
	## (a bot forgotten, a setup in script), so the plan registers and assigns again.
	var plan_epoch: int = 0
	## The game settings the plan follows and its generation (unique over worlds; a new base starts a new one).
	var plan_base: GSBotSettings = null
	var plan_gen: int = 0
	var brains_made: int = 0
	var _persona_rng := RandomNumberGenerator.new()

	## A brain's pickup errand keeps this world, which keeps the brain: unhooked as the game leaves, or neither is ever freed.
	## A gs-bot from level 87 holds the world weakly; this pack's floor is older.
	# hot-script: teardown only, once as the game leaves the tree.
	func release() -> void:
		for brain: GSBotBrain in brains.values():
			var errand := brain.get(&"pickup") as RefCounted  # perf-lint: allow dynamic_call an older gs-bot has no pickup; at teardown only
			if errand != null:
				errand.set(&"_world", null)  # perf-lint: allow dynamic_call the addon's private back reference, at teardown only

	## Which job (brain) the calling thread works on, for the log of its wall rays.
	func par_job(job: int) -> void:
		if _par_observe:
			_par_lock.lock()
			_par_job[OS.get_thread_caller_id()] = job
			_par_lock.unlock()

	## The pool for `bot_personas` [param mode], or null for "off". Loaded once from the `bot` profiles; a changed
	## mode sets the override, forgets who had what and bumps [member persona_epoch].
	func personas_for(mode: String) -> GSBotPersonaPool:
		if mode != _personas_text:
			_personas_text = mode
			persona_epoch += 1
			if _personas != null:
				_personas.set_override(mode if mode != PERSONAS_OFF else "")
				_personas.reset_assignments()
		if mode == PERSONAS_OFF:
			return null
		if _personas == null:
			_personas = GSBotPersonaPool.new()
			_persona_rng.seed = 0x5eed
			var n := _personas.load_from(GSProfileSet.create("gs-bot", "game-fatal-contact", GSBotPersona.KIND, GSBotPersona.schema()))
			_personas.set_override(mode)
			GSLog.info(CHANNEL, "bot personas loaded", {"personas": n, "override": mode})
		return _personas

	## The persona [param id] is dealt from [param pool].
	func deal_persona(pool: GSBotPersonaPool, id: int) -> GSBotPersona:
		return pool.deal(StringName(str(id)), _persona_rng)

	func _init(p_game: Object) -> void:
		game = p_game
		if game is Node:
			(game as Node).tree_exiting.connect(release)
		if game.has_signal(&"hit_confirmed"):
			game.connect(&"hit_confirmed", _on_hit)
		if game.has_signal(&"player_added"):
			game.connect(&"player_added", _hear_player)
		if game.has_signal(&"map_changed"):
			game.connect(&"map_changed", _on_map_changed)
		for p in game.call("players"):
			_hear_player(p)
		walkable_fn = _walkable_near
		# The lambdas hold the box, not self: a lambda on self in a field of self is a reference cycle.
		var box := _par_arsenal
		var rated := _rated
		_rater = func(def: Object) -> float:
			var held: Variant = rated.get(def)
			if held == null:
				held = GSBotArms.rate(def)
				rated[def] = held
			return held
		GSBotArms.wire(self, func() -> Variant: return p_game.get("weapon_drops"), func() -> Object: return box[0] if box[0] != null else _any_arsenal(p_game), _rater)

	## Players in the game on [param tick], counted once a tick however many bots ask.
	func player_count(tick: int) -> int:
		if tick != _count_tick or tick < 0:
			_count_tick = tick
			_count = (game.call(&"player_ids") as Array).size()
		return _count

	## Rebuilds the contacts once a tick, however many bots ask.
	func refresh(tick: int, rate: float) -> void:
		tick_rate = maxf(rate, 1.0)
		if tick == _tick:
			return
		_tick = tick
		var shifted: Variant = game.get(&"clock_shift") if game != null else null  # perf-lint: allow dynamic_call once a tick, the game is untyped here
		clock_shift = shifted if shifted is float else 0.0
		pvs.bind(game)
		contacts_version = tick
		_contacts.clear()
		_players.clear()
		_rated.clear()
		_tunables = null
		var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		var teams := _team_mode()
		var eye := FcPlayer.eye_height()
		var aim := CHEST * FcPlayer.stand_height() / 1.8
		var rows := _bot_rows.begin()
		var players: Array[FcPlayer] = game.players()
		if not _native_contacts.build(self, players, tick, eye, aim, teams, rows):
			for p: FcPlayer in players:
				var c := _contact_of(p, tick, eye, aim, teams)
				_contacts.append(c)
				if rows:
					_bot_rows.add(c)
				_players[c.id] = p
		if _by_id.size() != _contacts.size():
			# Someone left: only this tick's players have a contact.
			_by_id.clear()
			for c: GSBotContact in _contacts:
				_by_id[c.id] = c
		var t_hand := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		_bot_rows.hand(self, tick)
		if t_hand != 0: FcFrameProbe.lap(&"br_hand", t_hand)
		var t_obj := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		_objective_refresh(teams)
		if t_obj != 0: FcFrameProbe.lap(&"brc_objective", t_obj)
		if t_lap != 0: t_lap = FcFrameProbe.lap(&"br_contacts", t_lap)
		if tiers != null:
			_tier_begin()
		if t_lap != 0: t_lap = FcFrameProbe.lap(&"br_tiers", t_lap)
		_near_refresh(_contacts, FcHullGrid.enabled)
		if t_lap != 0: FcFrameProbe.lap(&"br_near", t_lap)

	## [param p]'s contact for this tick: last tick's object, every field written again, as a fresh one would be, without a
	## new object per player per tick.
	func _contact_of(p: FcPlayer, tick: int, eye: float, aim: float, teams: bool) -> GSBotContact:
		var c: GSBotContact = _by_id.get(p.player_id)
		if c == null:
			c = GSBotContact.new()
			c.id = p.player_id
			_by_id[c.id] = c
		c.eye_height = eye
		c.aim_height = aim
		c.alive = p.is_alive()
		c.team = p.team if teams else 0
		if p.controller != null:
			var state := p.controller.state
			if FcPlayer.body_cols:
				# One read of the state's columns (GSFpsStateColumns, gs-player-controller 36, by name so older builds
				# parse) instead of a getter per field, each rebuilding its Vector3: the contact loop is per player per tick.
				var f: PackedFloat64Array = state.get(&"_f")  # perf-lint: allow dynamic_call by name so older builds parse; one read replaces six getters
				c.position = Vector3(f[0], f[1], f[2])
				c.velocity = Vector3(f[3], f[4], f[5])
				c.view_yaw = f[12]
				_motion_cols(c, f)
			else:
				c.position = state.position
				c.velocity = state.velocity
				c.view_yaw = state.yaw
				_motion_of(c, state)
			c.view_pitch = state.pitch
		else:
			c.position = p.global_position
			c.velocity = Vector3.ZERO
			c.view_yaw = NAN
			c.view_pitch = NAN
			c.grounded = true
			c.sliding = false
			c.wall_running = false
			c.air_jump_ready = false
		c.health = p.health.health / p.health.max_health if p.health != null and p.health.max_health > 0.0 else 1.0
		var t_c := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		c.loadout = _loadout_of(p, tick)
		if t_c != 0: t_c = FcFrameProbe.lap(&"brc_loadout", t_c)
		_weapon_of(c, p)
		if t_c != 0: FcFrameProbe.lap(&"brc_weapon", t_c)
		return c

	## The flags as the HUD shows them, or the hill, into [member GSBotWorld.objective], for the bots' team jobs (defend,
	## attack, support). Outside those modes the objective is empty and every bot roams as in a free-for-all.
	func _objective_refresh(teams: bool) -> void:
		var objectives: Variant = game.get("objectives") if teams else null
		var ctf: Variant = objectives.get("ctf") if objectives is Object else null
		if not (ctf is GSObjectiveCtf):
			var hill := FcControlPoints.front_of(objectives) if objectives is Object and objectives.get("layout") == &"cp" else _hill_of(objectives)  # perf-lint: allow dynamic_call objectives is any mode's node; one read per objective refresh
			if hill != null:
				if objective == null:
					objective = GSBotObjective.new()
					plan_epoch += 1
				objective.set_point(hill.def.area.centre, hill.def.area.radius, hill.owner_team)
			elif objective != null:
				objective.clear_flags()
			return
		if objective == null:
			objective = GSBotObjective.new()
			plan_epoch += 1
		var flags: Array[GSObjectiveFlag] = (ctf as GSObjectiveCtf).flags()
		for flag in flags:
			if flag == null or flag.def == null or flag.def.area == null:
				continue
			var team := flag.home_team()
			var capture := Vector3.INF
			for other in flags:
				if other != null and other != flag and other.home_team() != team:
					var area := other.capture_area_for(team, flags)
					if area != null:
						capture = area.centre
					break
			var carrier := -1
			if flag.state == GSObjectiveFlag.State.CARRIED and flag.carrier.is_valid_int():
				carrier = flag.carrier.to_int()
			objective.set_flag(team, flag.def.area.centre, flag.position(), carrier, int(flag.state), capture)
		# Attackers on a long route gather first (gs-bot GSBotMuster), on a host that has it.
		if _musters:
			var muster: Object = objective.get(&"muster")  # perf-lint: allow dynamic_call read by name so a gs-bot below MUSTER_LEVEL still parses; one read per objective refresh
			if muster != null:
				muster.call(&"update", objective, _contacts, float(_tick) / tick_rate + clock_shift)  # perf-lint: allow dynamic_call as above

	## The hill of a hill mode, or null.
	func _hill_of(objectives: Variant) -> GSObjective:
		var manager: Variant = objectives.get("manager") if objectives is Object else null
		if not (manager is GSObjectiveManager):
			return null
		var hill := (manager as GSObjectiveManager).objective(HILL)
		return hill if hill != null and hill.def != null and hill.def.area != null else null

	## Hands the tiers the live people's eyes and views and the bots' positions (a person is a contact with no brain),
	## or empty lists when the tiers do not apply at this many contacts.
	func _tier_begin() -> void:
		var t := table()
		var applies: bool = tiers.applies(t.size() if t != null else _contacts.size())
		if not (applies and t != null and _native_contacts.read_tier_rows(brains, _tick)):
			FcBotContacts.tier_rows(t, _contacts, brains, applies)
		tiers.begin(_contacts.size(), FcBotContacts.tier_eyes, FcBotContacts.tier_looks, FcBotContacts.tier_ids, FcBotContacts.tier_at)

	## What the player carries, rated: 33 slot reads and ratings per player for what only a pickup, a shot or a
	## reload changes. Kept until the arsenal's [code]revision()[/code] (gs-weapon API 51) or the arsenal itself
	## changes; an older gs-weapon falls back to one rebuild in [constant LOADOUT_EVERY] ticks (offset by id).
	func _loadout_of(p: FcPlayer, tick: int) -> Dictionary:
		var held: LoadoutHeld = _loadouts.get(p.player_id)
		if held == null:
			held = LoadoutHeld.new()
			_loadouts[p.player_id] = held
		var arsenal: Object = p.arsenal
		if arsenal != null:
			var id := arsenal.get_instance_id()
			if held.arsenal_id != id:
				held.arsenal_id = id
				held.has_revision = arsenal.has_method(&"revision")
				held.by_revision = false
			if held.has_revision:
				var rev: int = arsenal.call(&"revision")  # perf-lint: allow dynamic_call by name so gs-weapon below API 51 parses; one call replaces 33 slot reads
				if held.by_revision and held.at == rev:
					return held.loadout
				held.loadout = FcBotArms.loadout_of(p.arsenal, _rated) if FcBotArms.enabled else GSBotArms.loadout_of(arsenal, _rater)
				held.by_revision = true
				held.rated = true
				held.at = rev
				return held.loadout
		if held.rated and not held.by_revision and (tick + p.player_id) % LOADOUT_EVERY != 0 \
				and tick >= held.at and tick - held.at < LOADOUT_EVERY:
			return held.loadout
		held.loadout = GSBotArms.loadout_of(arsenal, _rater)
		held.by_revision = false
		held.rated = true
		held.at = tick
		return held.loadout

	## The class of the weapon in hand and how full its magazine is, for the bot's play style.
	## Set by name: the fields exist from gs-bot [constant STYLE_LEVEL], and a host below it still parses this file.
	func _weapon_of(c: GSBotContact, p: FcPlayer) -> void:
		if not _styled:
			return
		var slot: GSWeaponSlot = p.arsenal.current() if p.arsenal != null else null
		if slot == null or slot.def == null:
			c.set(&"weapon_class", &"")
			c.set(&"magazine", -1.0)
			return
		var def := slot.def
		var klass: Variant = _classes.get(def)
		if klass == null:
			klass = _class_of(def)
			_classes[def] = klass
		c.set(&"weapon_class", klass)
		c.set(&"magazine", float(slot.magazine) / float(def.magazine) if def.magazine > 0 else -1.0)

	## A weapon's style class: its id (with or without a pack's `aw_` prefix) in [constant STYLE_CLASS], else its tags.
	static func _class_of(def: GSWeaponDef) -> StringName:
		var id := String(def.id)
		var known: Variant = STYLE_CLASS.get(FcModern.stand(StringName(id.trim_prefix("aw_"))))
		if known != null:
			return known
		if def.tags.has(&"melee"):
			return &"melee"
		if def.tags.has(&"scoped"):
			return &"sniper"
		if def.tags.has(&"thrown") or def.tags.has(&"grenade"):
			return &"throw"
		return &"rifle" if def.tags.has(&"automatic") else &""

	## Arsenal of any player: its catalogue knows every weapon lying about.
	static func _any_arsenal(g: Object) -> Object:
		for p: FcPlayer in g.call("players"):
			return p.arsenal
		return null

	## What the bot's body is doing, and whether the game would honour an air-jump press now.
	func _motion_of(c: GSBotContact, state: GSFpsState) -> void:
		c.grounded = state.mode == GSFpsState.Mode.GROUND
		c.sliding = state.slide_time >= 0.0
		c.wall_running = state.wall_run_time >= 0.0
		if _tunables == null:
			_tunables = _body_tunables()
		var tunables := _tunables
		c.air_jump_ready = tunables.launch_enabled and state.launch_cooldown_left <= 0.0

	## [method _motion_of] from the state's columns [param f]: mode 9, slide time 17, launch cooldown 19, wall run time 22.
	func _motion_cols(c: GSBotContact, f: PackedFloat64Array) -> void:
		c.grounded = int(f[9]) == GSFpsState.Mode.GROUND
		c.sliding = f[17] >= 0.0
		c.wall_running = f[22] >= 0.0
		if _tunables == null:
			_tunables = _body_tunables()
		c.air_jump_ready = _tunables.launch_enabled and f[19] <= 0.0

	## The nearest map surface along a direction, for the walls a bot could run beside.
	## Gets the world ready for brains on other threads; false when the game's trace is one this cannot ask from them.
	## Starts what a worker would otherwise start (the imported map's mesh bake) on the calling thread first.
	func par_begin() -> bool:
		if _los_at != _tick:
			_los_bind()
		if _los_trace == null:
			return false
		_par_trace = _los_trace
		_par_observe = _par_trace.ray_observer.is_valid()
		_par_job.clear()
		_par_rays.clear()
		_par_arsenal[0] = _any_arsenal(game)
		_par_physics = false
		_par_space = null
		_par_trace_glass = _trace_glass(_par_trace)
		if _par_trace is GSTracePhysics:
			var bound: World3D = (_par_trace as GSTracePhysics)._world
			if bound == null:
				return false
			_par_space = bound.direct_space_state
			if _par_space == null:
				return false
			_par_physics = true
		elif not _par_trace is GSTraceFlat:
			return false
		# The jail glass rule applies on a map with a collision root, as _line_of_sight has it.
		_par_glass = false
		if _cell_root() != null:
			if _par_space == null:
				return false
			_par_glass = true
		var t_pb := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		var _nav_warm := _nav_for_map()
		var _surf_warm := surf_for_map()
		if t_pb != 0: t_pb = FcFrameProbe.lap(&"pb_warm", t_pb)
		# The brain prunes both each think; once here, theirs find nothing to remove.
		prune_sight_blockers(now())
		var _heard := sounds_after(1 << 60, now())
		# The drop table for this tick, packed here once: the pickup on every worker reads it without the lock.
		if _drops_prep:
			call(&"prepare_drops")  # perf-lint: allow dynamic_call once per tick; named so a gs-bot below DROPS_PREP_LEVEL parses
		if t_pb != 0: t_pb = FcFrameProbe.lap(&"pb_prune_drops", t_pb)
		_sight_par = _sight_bind(true)
		if t_pb != 0: t_pb = FcFrameProbe.lap(&"pb_sight", t_pb)
		# Each player's shot speed, once on main: a worker's projectile_speed reads it without a lock (it was the
		# top world query at 32 bots, 43 us a call waiting on _par_lock). Brains never switch guns while in par.
		_proj_prepare()
		if t_pb != 0: FcFrameProbe.lap(&"pb_proj", t_pb)
		par = true
		return true

	func now() -> float:
		return float(maxi(_tick, 0)) / tick_rate + clock_shift

	## Through this tick's [GSBotContactTable] when gs-sim filled one (cvar `bot_contact_table`): its view, written on this read.
	func contact(id: int) -> GSBotContact:
		var t := table()
		return t.contact_by_id(id) if t != null else _by_id.get(id)

	func contacts() -> Array:
		var t := table()
		return t.contacts() if t != null else _contacts

	func contact_of(all: Array, id: int) -> GSBotContact:
		return contact(id) if is_same(all, _contacts) or (all.is_empty() and table() != null) else GSBotWorld.find(all, id)

	const SPAWN_THINNING := 25.0
	static func _near_any(points: PackedVector3Array, at: Vector3, within: float) -> bool:
		for point in points:
			if point.distance_to(at) < within:
				return true
		return false

	## Spawns and landings, repeated where people stand once the game has recorded enough of it.
	func waypoints() -> PackedVector3Array:
		if par:
			_par_lock.lock()
			var held := _waypoints()
			_par_lock.unlock()
			return held
		var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		var points := _waypoints()
		if t_lap != 0: FcFrameProbe.lap(&"bot_waypoints", t_lap)
		return points

	func _waypoints() -> PackedVector3Array:
		# Every replan asks (GSBotGoal's spots too); spawns and landings are gathered once per tick, the weighting keeps its own cache.
		if _waypoints_tick != _tick or _tick < 0:
			_waypoints_held = _places()
			_waypoints_tick = _tick
		var stats: Variant = game.get("demo_stats")
		return (stats as Object).call(&"weight_waypoints", _waypoints_held) if stats is Object else _waypoints_held

	func _places() -> PackedVector3Array:
		var out := PackedVector3Array()
		var map: Variant = game.get("map")
		var spawns: Array = (map as Object).get("spawns") if map is Object else []
		var surf := surf_for_map()
		for spawn: Transform3D in spawns:
			# A combat surf map has dozens of spawns on one platform (surf_snipers_island: 48); each as a waypoint outweighed the few landings and ramp starts a ride is taken from, and the bots never rode.
			# With ride edges linked, spawns closer than this to one kept are one place.
			if surf != null and out.size() > 0 and _near_any(out, spawn.origin, SPAWN_THINNING):
				continue
			out.append(spawn.origin)
		if surf != null:
			out.append_array(surf.call(&"landing_points"))
		return out

	## The nearest standable point of the mesh, for a bot that cannot free itself; INF off it.
	func _walkable_near(at: Vector3) -> Vector3:
		var nav := _nav_for_map()
		return nav.closest(at) if nav != null and nav.is_ready() else Vector3.INF

	## Whether an imported map's mesh is still baking or its edges still joining (each call steps that); false on a built-in map or once done.
	func is_route_pending() -> bool:
		if _nav == null or _nav_map != game.get("map"):
			return false
		return _nav.is_baking() or ((_joining or _link_busy or _nav.is_ready()) and not warm())

	## How fast the held weapon's shot flies, m/s; 0 for hitscan, a swing or a throw.
	func projectile_speed(shooter: GSBotContact) -> float:
		if par:
			# Filled by par_begin and only read while par is on: no lock.
			var tuning: GSWeaponBallistics = _par_proj_tuning.get(shooter.id) if shooter != null else null
			return _flight_speed(tuning)
		var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
		var speed := _projectile_speed(shooter)
		if t_lap != 0: FcFrameProbe.lap(&"bot_proj_speed", t_lap)
		return speed

	func _projectile_speed(shooter: GSBotContact) -> float:
		return _projectile_speed_of(_players.get(shooter.id) if shooter != null else null)

	## Each player's tuning for [method projectile_speed] in par, again only for rows gs-sim found moved, else for every player.
	# hot-script: walks only the players gs-sim's gather says changed weapon
	func _proj_prepare() -> void:
		_bullet_rules = game.combat_feel.ballistics
		var moved: Variant = _native_contacts.take_arm_moved(self, _tick)
		if moved == null or not FcBotContacts.proj_moved:
			_par_proj_tuning.clear()
			for id: int in _players:
				_par_proj_tuning[id] = _projectile_tuning_of(_players[id])
			return
		var list: Array = moved[0]  # perf-lint: allow untyped_array the gather's plain list
		var rows: PackedInt32Array = moved[1]
		for i: int in rows:
			var p: FcPlayer = list[i]
			_par_proj_tuning[p.player_id] = _projectile_tuning_of(p)
		FcBotContacts.proj_ticks += 1
		FcBotContacts.proj_kept += _players.size() - rows.size()
		if FcBotContacts.verify:
			FcBotContacts.verified += 1
			var differs := _par_proj_tuning.size() != _players.size()
			for id: int in _players:
				if differs:
					break
				differs = _par_proj_tuning.get(id) != _projectile_tuning_of(_players[id])
			if differs:
				FcBotContacts.mismatches += 1
				push_error("bot contacts: the shot speeds kept from the moved rows differ from every player's gun")

	func _projectile_speed_of(p: FcPlayer) -> float:
		var tuning := _projectile_tuning_of(p)
		return _flight_speed(tuning)

	## [param p]'s held weapon's ballistics when it shoots a projectile, else null.
	func _projectile_tuning_of(p: FcPlayer) -> GSWeaponBallistics:
		var def: GSWeaponDef = p.arsenal.current_def() if p != null and p.arsenal != null else null
		if def == null:
			return null
		# The path test once per definition: par_begin asks for every player every tick, and it was most of the cost.
		var shoots: Variant = _projectile_def.get(def)
		if shoots == null:
			shoots = def.behaviour_path.ends_with(PROJECTILE_BEHAVIOUR) or GSWeaponTrajectory.is_simulated(def.tuning as GSWeaponBallistics)
			_projectile_def[def] = shoots
		if not shoots or not (def.tuning is GSWeaponBallistics):
			return null
		return def.tuning as GSWeaponBallistics

	func _team_mode() -> bool:
		var mode: Variant = game.get("mode")
		return mode is Object and (mode as Object).has_method("is_team_mode") and bool((mode as Object).call("is_team_mode"))

	## Every shot is a sound; a swing or a throw is a quieter one.
	func _hear_player(p: Object) -> void:
		if not (p is FcPlayer) or p.has_meta(&"fc_bot_heard"):
			return
		p.set_meta(&"fc_bot_heard", true)
		var body := p as FcPlayer
		body.used.connect(func(outcome: GSWeaponOutcome) -> void:
			if outcome == null or not outcome.used:
				return
			var loud := 1.0 if not outcome.shots.is_empty() or not outcome.spawns.is_empty() else 0.3
			emit_sound(body.muzzle_position(), loud, body.player_id, now())
		)

	func _on_hit(attacker: int, victim: int, _amount: float, _point: Vector3, _headshot: bool, _lethal: bool) -> void:
		var brain: GSBotBrain = brains.get(victim)
		if brain == null:
			return
		if not brains.has(attacker):
			woken[victim] = true
		var from := contact(attacker)
		brain.hurt(from.eye() if from != null else Vector3.INF, now())
