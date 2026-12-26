extends Node

const FcContent := preload("fc_content.gd")
const FcHordeRows := preload("fc_horde_rows.gd")
const FcPlayer := preload("fc_player.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNpcs := preload("fc_npcs.gd")
const FcStats := preload("fc_stats.gd")

## Monsters in the arena: gs-npc, gs-npc-ai and gs-npc-ai-director, joined to
## gs-combat.
##
## [b]The three NPC addons deliberately know nothing about damage, and this is the file
## that pays for it.[/b] gs-npc ships a `damage` method for a game with no combat
## layer and hands the job to the game when there is one; gs-combat has never heard of
## an NPC and only knows entity ids, hitboxes and health. Twenty lines join them, and
## they are these — plus one rule about id spaces that is the whole reason this works
## at all.
##
## [b]An NPC's combat entity id comes from [GSEntityTable] and carries its kind.[/b]
## [FcPlayer] still uses the gs-server session id as its entity id, which is a
## small integer; a monster used to use its own engine instance id modulo a million,
## which collides with another monster rather than with a player -- and the symptom of
## that is a monster that stops taking damage, not a shot that kills somebody else.
## Table serials cannot collide and [method is_npc_entity] asks the id what it is
## instead of comparing it against a constant.
##
## [codeblock]
## var horde := FcHorde.new()
## horde.game = game
## add_child(horde)
## horde.setup()
## horde.enabled = true
## [/codeblock]
##
## [b]Server-authoritative and unpredicted[/b], for gs-props' reason twice over: a
## brain runs a behaviour tree against a blackboard with lifetimes on it, which is not
## something two machines reproduce from the same inputs.

const CHANNEL := "arena.horde"

## The registry name a brain reaches this through. See `fc_npc_brain.gd`.
const SERVICE := &"arena_horde"

## Where a monster's combat entity id comes from. See [GSEntityTable].
##
## [b]This replaces a scheme that could collide, silently, and lose a monster its
## health.[/b] It was `ENTITY_BASE + (npc.instance_id % ENTITY_BASE)` with
## `ENTITY_BASE = 1_000_000` -- and the engine's instance ids are neither small nor
## dense, so two monsters whose ids differ by a multiple of a million produce one
## entity id. The second `register_health` then overwrites the first and the loser
## simply stops taking damage. Nothing errors, and nothing could: a health record
## registered twice under one key is a legitimate thing for a dictionary to hold.
##
## Serials from a table cannot do that, and they carry their kind, so
## [method is_npc_entity] is a real question rather than a range check.
##
## [b]The old comment's constraint still holds and is worth keeping.[/b] An entity id
## travels through a [GSDamage] and a scoreboard key as text and back, so it has to
## stay below the point where a float stops counting integers exactly. A monster id is
## `2 * 10^12 + serial`; the limit is 2^53, about 9 * 10^15, which leaves three orders
## of magnitude. It is also a million times further above any plausible session id than
## the old constant was, which is what keeps the player half of this game -- where an
## entity id IS a session id -- unable to collide with it.
##
## [b]The player half is deliberately NOT converted, and that is a measured decision
## rather than an oversight.[/b] In this game an entity id and a session id are the
## same integer, and seven things depend on it: gs-match scoreboard keys, gs-effects'
## per-entity scales, gs-stats rows, gs-spectate, the player-stack roster, the kill
## feed on the wire, and the client that rebuilds one from two ints it was sent.
## Moving players onto the table means translating at every one of those boundaries in
## the same pass -- and gs-effects is keyed from BOTH spaces today
## (`damage_taken_scale(damage.victim)` against `move_speed_scale(session_id)`), so a
## half-done conversion is an effect layer that silently stops applying to damage.
## Monsters were the half that was broken; they are the half that moved.

## A monster died. Carries the killer's player id, or 0 for the world.
signal npc_killed(npc: GSNpcInstance, killer_id: int)

## A wave was placed. For a HUD, and for a test that needs to know it happened.
signal wave_spawned(at: Vector3, count: int)

@export_group("Pacing")

## Whether the director spawns anything at all.
##
## Off by default. A deathmatch is a deathmatch; monsters are a mode, and
## [member FcMode.id] is what turns them on.
@export var enabled: bool = false

## Metres between the spawn points taken from the navigation graph.
##
## [b]Not a nicety.[/b] [method GSNpcDirector.choose_spawn_point] walks every
## candidate and raycasts from each player to the ones inside the distance band, so an
## unthinned two-metre grid over a forty-metre Fatal Contact is a few thousand raycasts per
## wave, several times a minute, on the server.
@export_range(2.0, 40.0, 1.0) var spawn_spacing: float = 7.0

## Typed as its native base on purpose: a typed reference back to fc_game.gd closes a
## preload cycle, and GDScript never frees the parser trees of scripts in a cycle (CI perf-smoke mem_mb).
var game: Node = null

var spawner: GSNpcSpawner = null
var director: GSNpcDirector = null
var senses: GSNpcSenses = null

## The monsters' squads: one per catalogue `"squad"`, so a kind shares what it sees and only
## `"attackers"` of it go at one player while the rest surround. On the spawner as metadata.
var squads: GSNpcAiSquads = GSNpcAiSquads.new()

## What the monsters can hear: every shot a player fires, every rocket in the air, every
## explosion. A monster you shoot from out of its sight comes to find you; one under a
## rocket gets out from under it.
var sounds: GSNpcAiSounds = GSNpcAiSounds.new()

## How far a shot is heard, in metres, by a monster of alertness 1. Most of the arena: a
## gunfight is not a secret.
const GUNFIRE_RADIUS := 32.0

## How far an explosion is heard.
const EXPLOSION_RADIUS := 45.0

## How far a gunner's shot travels before it is spent, in metres.
const GUNNER_RANGE := 60.0

## What the monsters have learned of where players go, kept per map in `user://npc_heat`
## across restarts and patrolled by the monsters with the tactics for it. See
## [GSNpcAiHeatKeeper].
var heat: GSNpcAiHeatKeeper = GSNpcAiHeatKeeper.new("user://npc_heat", "arena")

## Whether the learned traffic is read from and written to disk, as well as
## [member FcGame.persist_npc_heat] — both, so a suite can be sure either way.
var persist_heat: bool = true

## A rocket is dangerous this far beyond its splash, so a monster clears it rather than
## standing exactly on the edge of the blast.
const DANGER_MARGIN := 1.0

## The graph the monsters walk on, rebuilt on every map change.
var nav: GSNpcNavData = null

## Where the monsters' nodes go. A child of this, so a map change frees one node.
var _world: Node3D = null

## entity id -> [GSNpcInstance]. The combat side of the id space.
var _by_entity: Dictionary = {}

## entity id -> [GSHitboxSet], so a monster can be shot.
var _hitboxes: Dictionary = {}

## The players as perception candidates, rebuilt once per tick.
##
## Once per tick and not once per monster: forty monsters each building their own list
## of sixteen players is six hundred allocations a tick to answer one question.
var _candidates: Array = []

## The same players from their native rows, while `sv_native_horde` is on.
var _rows := FcHordeRows.new()

var _registered: bool = false


func _exit_tree() -> void:
	if spawner != null:
		heat.save(spawner.now())

	if _registered:
		GSRegistry.unregister_instance(SERVICE, self)
		_registered = false


## Builds the spawner, the director and the navigation over the game's current map.
func setup() -> GSResult:
	if game == null or game.combat == null:
		return GSResult.fail(
			GSError.CODE_STATE, "The horde needs a game that has been set up."
		)

	_rows.game = game
	_world = Node3D.new()
	_world.name = "Monsters"
	add_child(_world)

	senses = GSNpcSenses.new()
	senses.switch_ratio = 0.55
	senses.commitment_grace = 3.0
	# Off. This game's collision is analytic — there is no physics space on a
	# dedicated server for a raycast to travel through — so a line-of-sight test would
	# answer "clear" for every pair and cost a query per candidate per monster to do
	# it. The definitions still carry `require_line_of_sight`, because a listen server
	# with a physics space is a different deployment and this is one assignment.
	senses.line_of_sight_enabled = false

	spawner = GSNpcSpawner.new()
	spawner.name = "Npcs"
	spawner.catalogue = FcNpcs.catalogue()
	spawner.limits = FcNpcs.limits()
	spawner.authoritative = game.is_authority
	spawner.world_ref = GSNodeRef.of_path(NodePath("../Monsters"))
	spawner.smooth_paths = true
	spawner.allow_partial_paths = true
	# Before add_child, and it has to be: GSNpcSpawner._ready makes its own senses
	# when it finds none, so assigning afterwards leaves this one built, configured
	# and read by nobody — with the spawner running on defaults that look identical
	# until a monster refuses to give up on somebody behind a pillar.
	spawner.senses = senses
	# Before the first spawn, so no monster ever thinks a tick at the wrong skill, joins no
	# squad, or misses a sound.
	if game.npc_skill != null:
		game.npc_skill.attach(spawner)
	squads.attach(spawner)
	sounds.attach(spawner)
	heat.persist = persist_heat and game.persist_npc_heat
	add_child(spawner)
	# Each kind's scene and brain now, while the map loads, not on its first spawn (gs-npc: about 30 ms a kind).
	var _warmed := spawner.warm()

	spawner.spawned.connect(_on_spawned)
	spawner.removed.connect(_on_removed)
	spawner.died.connect(_on_died)

	director = GSNpcDirector.new()
	director.name = "Director"
	director.spawner = spawner
	director.rules = _rules()
	# Weighted by repetition: grunts are the bulk, and a gunner is one in five.
	director.population = [
		FcNpcs.GRUNT, FcNpcs.GRUNT, FcNpcs.STALKER, FcNpcs.BRUTE, FcNpcs.GUNNER,
	]
	director.enabled = enabled
	add_child(director)

	director.wave_spawned.connect(
		func(at: Vector3, count: int) -> void: wave_spawned.emit(at, count)
	)

	var built := rebuild_navigation()

	if not built.ok:
		return built

	# The game's kills come through here, not through gs-match. A monster is not on
	# the scoreboard and must never be given a row on it.
	game.non_player_killed.connect(_on_entity_killed)
	game.map_changed.connect(_on_map_changed)

	GSRegistry.register(SERVICE, self)
	_registered = true

	return GSResult.success(self)


## Regenerates the graph and the spawn points for the game's current map.
##
## [b]Called on every map change, and the digest is why it can be trusted.[/b]
## [method GSNpcNavData.matches] distinguishes "a graph for this map" from "a graph
## for a map with the same name" — the second being a graph whose monsters walk
## through the walls somebody added since.
func rebuild_navigation() -> GSResult:
	if game == null or game.map == null:
		return GSResult.fail(GSError.CODE_STATE, "There is no map to navigate.")

	nav = FcNpcs.nav_for(game.map)

	var valid := nav.validate()

	if not valid.ok:
		return valid.wrap("Fatal Contact navigation graph is not usable")

	var applied := spawner.set_nav_data(nav)

	if not applied.ok:
		return applied

	# Walking only, so a horde does not try to stand on a ledge the generator marked
	# as somewhere to avoid.
	var kept := director.set_spawn_points_from_nav(
		nav, spawn_spacing, GSNpcNavFilter.walking_only()
	)

	if kept <= 0:
		return GSResult.fail(
			GSError.CODE_STATE,
			"The map produced no navigable spawn points.",
			String(game.map.id)
		)

	GSLog.info(CHANNEL, "navigation built", {
		"map": String(game.map.id),
		"points": nav.point_count(),
		"edges": nav.edge_count(),
		"spawns": kept,
	})

	return GSResult.success(kept)


## What a horde's pacing looks like in a room rather than in a campaign.
func _rules() -> GSNpcDirectorRules:
	var rules := GSNpcDirectorRules.new()

	rules.peak_per_player = game.config.horde_peak_per_player
	rules.build_up_per_player = game.config.horde_build_up_per_player
	rules.relax_per_player = game.config.horde_relax_per_player
	rules.absolute_cap = game.config.horde_cap

	rules.peak_stress = 0.7
	rules.sustain_seconds = 5.0
	rules.fade_seconds = 7.0
	rules.relax_seconds = 20.0

	# Fatal Contact is forty metres across, so the co-operative survival shooters' "spawn
	# seventy metres ahead along the critical path" is off the map. These are one room's distances, and
	# there is no route to spawn ahead along — a deathmatch has no direction of
	# travel, which is why `spawn_ahead` is small rather than absent: the director
	# still prefers to put a wave where the fight is going rather than behind it.
	rules.spawn_min_distance = game.config.horde_spawn_min_distance
	rules.spawn_max_distance = game.config.horde_spawn_max_distance
	rules.spawn_ahead = 8.0
	rules.behind_fraction = 0.35
	rules.spawn_out_of_sight = false

	rules.spawn_burst = game.config.horde_spawn_burst
	rules.spawn_interval = game.config.horde_spawn_interval
	rules.reclaim_interval = 3.0

	rules.stress_per_damage = 1.1
	rules.stress_threat_radius = 7.0

	return rules


# --- The tick --------------------------------------------------------------

## Advances the whole horde one tick. Called from the game's tick, never a frame clock.
##
## [b]The order matters the same way the game's does.[/b] The candidate list is rebuilt
## first so every monster perceives where the players are AFTER they moved this tick;
## the spawner ticks next, which is what runs perception and every brain; the director
## last, because what it decides to spawn depends on the stress the tick just produced.
func tick(delta: float) -> void:
	if spawner == null or game == null:
		return

	var by_rows := _rows.note(game.state_table()) and _rows.perceive(spawner)
	if not by_rows:
		_rebuild_candidates()
		spawner.set_candidates(_candidates)
	_hear_rockets(delta)
	_learn(delta, by_rows)
	spawner.tick(delta)
	squads.prune()

	if director == null:
		return

	director.enabled = enabled
	if not _rows.report(director, game.state_table()):
		_report_players()

	director.tick(delta)


func _report_players() -> void:
	for player in game.players():
		if not player.is_alive():
			continue

		director.report_player(
			StringName(str(player.player_id)),
			player.controller.state.position,
			player.health.health / maxf(player.health.max_health, 1.0)
		)


## A player fired. Every monster in earshot hears it, and knows who.
##
## Called by [FcGame] for every tick a living player's weapon produced a shot or a
## rocket. Owned by the player's candidate id, so a monster that hears it remembers the
## shooter — and goes to look, if it has nothing better to do.
func note_fire(player_id: int, origin: Vector3) -> void:
	if spawner == null:
		return

	sounds.emit(
		GSNpcAiSounds.Kind.COMBAT, origin, GUNFIRE_RADIUS, spawner.now(), 0.5,
		StringName(str(player_id))
	)


## Every rocket in the air is a danger with its splash as its reach, for this tick only.
##
## Re-emitted every tick rather than once at launch, because a rocket's danger is where it
## IS: a monster flees from the rocket coming at it, not from the muzzle it left. And every
## detonation is an explosion, heard across the arena.
func _hear_rockets(delta: float) -> void:
	var projectiles = game.projectiles

	if projectiles == null:
		return

	if not projectiles.detonated.is_connected(_on_detonated):
		projectiles.detonated.connect(_on_detonated)

	for rocket in projectiles.in_flight():
		var reach := float(rocket[1]) + DANGER_MARGIN
		sounds.emit(
			GSNpcAiSounds.Kind.DANGER, rocket[0], reach * 3.0, spawner.now(), delta * 1.5,
			&"", reach
		)


## A gunner fired. Resolved by gs-combat like any player's shot — hitboxes, armour, the
## kill feed — and heard by every other monster, which is what draws the rest of a horde to
## a firefight one of them started.
##
## Returns the resolved shot, or null when none was taken.
func npc_shoot(npc: GSNpcInstance, origin: Vector3, aim_at: Vector3, amount: float) -> GSShot:
	if game == null or game.combat == null or npc == null or not npc.is_alive():
		return null

	var type: GSDamageType = game.combat.damage_type(FcContent.DAMAGE_BULLET)
	var direction := aim_at - origin

	if type == null or direction.length_squared() < 0.0001:
		return null

	var shot := GSShot.make(
		npc.def.id if npc.def != null else &"monster", entity_id_for(npc), game.current_tick(), 0
	)
	shot.origin = origin
	shot.direction = direction.normalized()
	shot.damage = amount
	shot.damage_type = type
	shot.max_range = GUNNER_RANGE
	# The pellet directions. A weapon builds them; a shot made by hand has none until this,
	# and gs-combat traces the pellets, not the direction — so without it every gunner
	# shot was resolved, counted and hit nothing, which a suite asking "did it hit" found.
	shot.scatter()
	var resolved: GSShot = game.combat.resolve_shot(shot)

	if spawner != null:
		sounds.emit(GSNpcAiSounds.Kind.COMBAT, origin, GUNFIRE_RADIUS, spawner.now(), 0.5)

	return resolved


## Samples where the players are into the heat map, and keeps it per map.
func _learn(delta: float, by_rows: bool) -> void:
	var positions: Array = []

	if by_rows:
		positions = Array(_rows.feet())
	else:
		for player in game.players():
			if player.is_alive():
				positions.append(player.controller.state.position)

	heat.tick(delta, game.map.id if game.map != null else &"", positions, spawner.now(), spawner)


func _on_detonated(at: Vector3, _spawn: GSWeaponSpawn) -> void:
	if spawner != null:
		sounds.emit(GSNpcAiSounds.Kind.COMBAT, at, EXPLOSION_RADIUS, spawner.now(), 0.5)


func _rebuild_candidates() -> void:
	_candidates.clear()

	for player in game.players():
		if not player.is_alive():
			continue

		var state: GSFpsState = player.controller.state

		# Loudness as a radius, which is the number this game already has: a running
		# player is heard further than a still one, and a crouching one barely at all.
		var speed: float = state.horizontal_speed()
		var loudness := 0.0 if speed < 0.5 else lerpf(4.0, 18.0, clampf(speed / 9.0, 0.0, 1.0))

		if state.is_crouched():
			loudness *= 0.4

		_candidates.append(GSNpcSenses.Candidate.new(
			StringName(str(player.player_id)),
			state.position + Vector3(0.0, 0.9, 0.0),
			&"player",
			loudness
		))


# --- Combat ----------------------------------------------------------------

## The combat entity id for a monster, or 0 when it has none.
##
## [b]A lookup now, not a formula.[/b] It was derived from the node's engine instance
## id, which is what made two monsters able to share an id; the table holds the
## node -> id direction so nothing has to derive anything.
func entity_id_for(npc: GSNpcInstance) -> int:
	if npc == null or game == null:
		return 0

	return game.entities.id_for_node(npc.node)


## Whether an entity id belongs to a monster rather than to a player.
##
## [b]A kind test rather than a range check.[/b] The id says what it names; this used
## to be `entity_id >= ENTITY_BASE`, which is a promise about a constant rather than a
## fact about the id, and it was the only thing standing between the two id spaces.
static func is_npc_entity(entity_id: int) -> bool:
	return GSEntity.is_kind(entity_id, GSEntity.KIND_NPC)


## A monster hitting a player. Called by the brain, through [GSRegistry].
##
## [b]It goes through gs-combat rather than through [GSHealth] directly.[/b] The
## resolver is what applies armour, the damage type's rules, spawn protection and the
## friendly-fire check, and a hit that skipped it would ignore all four — including
## spawn protection, which is the one whose absence a player notices immediately.
func npc_attack(npc: GSNpcInstance, victim_key: StringName, amount: float) -> void:
	if game == null or game.combat == null or npc == null or not npc.is_alive():
		return

	var victim := String(victim_key).to_int()
	var player: FcPlayer = game.player_for(victim)

	if player == null or not player.is_alive():
		return

	var type: GSDamageType = game.combat.damage_type(FcContent.DAMAGE_WORLD)

	if type == null:
		return

	var damage := GSDamage.make(entity_id_for(npc), victim, amount, type)
	damage.weapon_id = npc.def.id if npc.def != null else &"monster"
	game.combat.apply_damage(damage)


## Registers a monster as shootable and damageable.
##
## Both halves, and they are separate calls in gs-combat: hitboxes make it hittable,
## health makes it damageable. One without the other is a monster shots pass through,
## or one that takes hits and never dies.
##
## [b]The health is gs-combat's and the health gs-npc holds is a mirror.[/b] Two
## authorities over one number is how a monster ends up dying twice — once to the
## resolver and once to the spawner — so [method _on_health_changed] is the only writer
## on the gs-npc side.
func _register_combat(npc: GSNpcInstance) -> void:
	var opened: GSResult = game.entities.open(
		GSEntity.KIND_NPC,
		npc.node,
		&"",
		&"",
		game.sim_sec()
	)

	if not opened.ok:
		# The table refuses a node that is already an entity, which is the collision
		# the old scheme produced in silence. Refusing to register a second time is
		# the whole point; registering anyway is what used to cost a monster its
		# health.
		GSLog.error(CHANNEL, "could not open an entity for a monster", {
			"npc": String(npc.def.id) if npc.def != null else "?",
			"why": opened.error.message,
		})
		return

	var entity: int = (opened.value as GSEntityHandle).id
	var def := npc.def

	var set_node := GSHitboxSet.new()
	set_node.name = "Hitboxes"
	set_node.bounds_offset = Vector3(0.0, 0.9, 0.0)
	set_node.bounds_radius = 2.4

	var head := GSHitbox.new()
	head.name = "Head"
	head.group = GSHitGroup.HEAD
	head.shape = GSHitbox.Shape.SPHERE
	head.radius = 0.22
	head.position = Vector3(0.0, 1.5, 0.0)
	# Higher than the body's, so the shared surface between the two resolves to the
	# head every time rather than about half the time. Same reason FcPlayer does it.
	head.precedence = 10
	set_node.add_child(head)

	var body := GSHitbox.new()
	body.name = "Body"
	body.group = GSHitGroup.CHEST
	body.shape = GSHitbox.Shape.CAPSULE
	body.radius = 0.5
	body.height = 1.4
	body.position = Vector3(0.0, 0.8, 0.0)
	set_node.add_child(body)

	npc.node.add_child(set_node)

	var health := GSHealth.new()
	health.name = "Health"
	health.max_health = def.max_health if def != null else 100.0
	health.max_armour = 0.0
	health.regen_per_second = 0.0
	health.set_tick_rate(game.tick_rate)
	npc.node.add_child(health)
	health.reset(game.current_tick())

	set_node.register_with(game.combat, entity)
	game.combat.register_health(entity, health)
	game.combat.set_authoritative_origin(entity, npc.position())

	_by_entity[entity] = npc
	_hitboxes[entity] = set_node


func _forget_combat(npc: GSNpcInstance) -> void:
	var entity := entity_id_for(npc)

	if entity == 0:
		return

	if game != null and game.combat != null and is_instance_valid(game.combat):
		game.combat.forget(entity)

	# After the two erases read it, and after gs-combat has been told. The lookup
	# above goes through the table, so closing first would make `entity` unreachable
	# for everything below -- which is the ordering gs-entity's own notes warn about
	# and the reason `close()` never frees a node itself.
	if game != null:
		game.entities.close(entity, GSEntityTable.REASON_KILLED)

	_by_entity.erase(entity)
	_hitboxes.erase(entity)


# --- Events ----------------------------------------------------------------

func _on_spawned(npc: GSNpcInstance) -> void:
	_register_combat(npc)


func _on_removed(npc: GSNpcInstance, _reason: StringName) -> void:
	_forget_combat(npc)


func _on_died(npc: GSNpcInstance, by: StringName) -> void:
	var killer := String(by).to_int()
	npc_killed.emit(npc, killer)

	# The kill counts for the player who made it, and only for a player. A monster
	# that killed another monster — splash damage does this — must not be credited to
	# anybody, and `to_int()` on a monster's entity id gives a number whose KIND is
	# NPC, which is what the test is for.
	if game != null and game.progress != null and killer > 0 and not is_npc_entity(killer):
		if game.player_for(killer) != null:
			game.progress.record(killer, FcStats.NPC_KILLS)


## A combat entity that is not a player was killed.
##
## gs-combat owns the health and decided the death; the spawner has to be told so it
## frees the node, runs the brain's `died` hook and gives the budget back. Reporting
## it rather than calling [method GSNpcSpawner.remove] is what makes the brain's last
## chance to act actually happen.
func _on_entity_killed(entity_id: int, damage: GSDamage) -> void:
	if not is_npc_entity(entity_id):
		return

	var npc: GSNpcInstance = _by_entity.get(entity_id)

	if npc == null:
		return

	spawner.report_death(npc.instance_id, StringName(str(damage.attacker)))


func _on_map_changed(_map: FcMap) -> void:
	# Every monster belonged to the world that was just replaced. Their nodes are
	# children of this node rather than of the map, so nothing freed them — and a
	# monster left standing where a wall now is, on a graph built for the old
	# geometry, is worse than no monsters at all.
	if spawner != null:
		spawner.clear_all(GSNpcSpawner.REASON_CLEANUP)

	if senses != null and GSAddonApi.build_level("gs_npc") >= 6:
		senses.clear_sight_blockers()

	var rebuilt := rebuild_navigation()

	if not rebuilt.ok:
		GSLog.warn(CHANNEL, "the horde has no navigation for the new map", {
			"why": rebuilt.error.message
		})
		enabled = false


# --- Admin -----------------------------------------------------------------

## Places one monster by hand. What an admin command calls.
func spawn_one(npc_id: StringName, at: Vector3) -> GSNpcInstance:
	return spawner.spawn(npc_id, at) if spawner != null else null


func clear() -> int:
	return spawner.clear_all(GSNpcSpawner.REASON_ADMIN) if spawner != null else 0


func count() -> int:
	return spawner.world_count() if spawner != null else 0


func describe() -> Dictionary:
	return {
		"enabled": enabled,
		"monsters": count(),
		"nav": nav.describe() if nav != null else {},
		"spawner": spawner.describe() if spawner != null else {},
		"director": director.describe() if director != null else {},
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("horde     %s  %d monster(s)" % ["on" if enabled else "off", count()])

	if spawner != null:
		out.append_array(spawner.describe_lines())

	if director != null:
		out.append_array(director.describe_lines())

	return out
