extends RefCounted
## Utility grenades (flash, smoke, incendiary) on the server: fc_weapons' [GSUtilityZones] does the zones and
## blinds; this plugs Fatal Contact's players, world trace and combat into it. Flight, bounce and frag damage stay in
## [FcProjectiles], which already does them with the thrower grace and hitbox sweeps.

const FcPlayer := preload("fc_player.gd")
const FcBots := preload("fc_bots.gd")
const FcPlayerZones := preload("fc_player_zones.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const FcGrenadeCook := preload("fc_grenade_cook.gd")

const CHANNEL := "arena.grenades"

## fc_weapons API level that has GSUtilityZones (requires.floor.json).
const MIN_LEVEL := 4

## gs-bot API level that has GSBotBrain.blind_for and the world's sight blockers.
const BOT_LEVEL := 8

## gs-npc API level that has GSNpcInstance.blind_for and GSNpcSenses.add_sight_blocker.
const NPC_LEVEL := 6

## What an [signal effect] shows; the wire values live in the addon.
const Fx = GSUtilityZones.Fx

## `{fx, position, radius, seconds, victim}`: for the bridge to send and an offline client to show.
signal effect(info: Dictionary)

var game: Node = null
var rules: GSGrenadeRules = null
var zones: GSUtilityZones = null

## Where the grenade being resolved went off and how far it reaches: which monsters [method _victims] offers.
var _reach_at := Vector3.ZERO
var _reach := 0.0
var _zones := FcPlayerZones.new()


## Whether this build of fc_weapons can do it; the glue stays off below that.
static func supported() -> bool:
	return GSAddonApi.build_level("fc_weapons") >= MIN_LEVEL


static func utility_ids(defs: Array) -> Array[StringName]:
	return GSUtilityZones.utility_ids(defs)


## Starts following [param p_game]'s projectile layer. Server only; the game builds one per map.
func attach(p_game: Node) -> void:
	game = p_game
	if rules == null:
		rules = GSGrenadeRules.new()
	zones = GSUtilityZones.new()
	zones.rules = rules
	zones.victims = _victims
	zones.los = GSUtilityZones.los_from_ray(_blocked)
	zones.damage = _damage
	zones.effect.connect(effect.emit)
	game.projectiles.detonated.connect(_on_detonated)


func active_fires() -> int:
	return zones.active_fires() if zones != null else 0


func describe() -> Dictionary:
	return zones.describe() if zones != null else {}


## Once per game tick, server side.
func tick(delta: float) -> void:
	if zones != null:
		zones.tick(delta)


func _on_detonated(at: Vector3, spawn: GSWeaponSpawn) -> void:
	var def: GSWeaponDef = FcPlayer.weapon_catalogue().get_def(spawn.id)
	if not GSUtilityZones.is_utility(def):
		return

	var g := GSGrenade.from_spawn(spawn, def, rules)
	g.position = at
	_reach_at = at
	_reach = float(def.params.get(&"effect_radius", 0.0))
	# Blast damage stays off: the incendiary's splash was resolved by the projectile layer already.
	var events := zones.detonate(g, def)
	if g.kind == GSGrenade.FLASH and FcGrenadeCook.went_off_in_hand(spawn):
		_blind_holder(events, at, spawn.owner_entity)
	_tell_bots(events, at)
	GSLog.debug(CHANNEL, "utility grenade went off", {"kind": String(g.kind), "at": at})


## A flash in the hand blinds its holder for the whole duration, whichever way they look.
func _blind_holder(events: Array, at: Vector3, id: int) -> void:
	var holder: FcPlayer = game.player_for(id)
	if holder == null or not holder.is_alive():
		return
	var left := zones.ledger.blind(id, rules.flash_seconds, 1.0)
	effect.emit({"fx": Fx.BLIND, "position": at, "radius": 0.0, "seconds": left, "victim": id, "strength": 1.0})
	events.append({"event": "blind", "victim": id})


## A flashed bot goes blind for the ledger's seconds; a smoke cloud blocks every bot's line of sight.
func _tell_bots(events: Array, at: Vector3) -> void:
	_tell_monsters(events, at)

	if GSAddonApi.build_level("gs_bot") < BOT_LEVEL:
		return

	var world := FcBots.world_for(game)
	var now: float = game.sim_sec()

	for e: Dictionary in events:
		match String(e["event"]):
			"blind":
				var brain: GSBotBrain = world.brains.get(int(e["victim"]))
				if brain != null:
					brain.blind_for(now, zones.ledger.remaining(int(e["victim"])), at)
			"smoke":
				var _id := world.add_sight_blocker(at + Vector3(0.0, 1.6, 0.0), float(e["radius"]), now + float(e["seconds"]))


## Flashed monsters lose sight for the ledger's seconds; a smoke cloud blocks the horde's sight, hearing passes.
func _tell_monsters(events: Array, at: Vector3) -> void:
	var horde: Node = game.horde
	if GSAddonApi.build_level("gs_npc") < NPC_LEVEL or horde == null or horde.senses == null:
		return

	for e: Dictionary in events:
		match String(e["event"]):
			"blind":
				var npc: GSNpcInstance = _monster_for(int(e["victim"]))
				if npc != null:
					npc.blind_for(horde.spawner.now(), zones.ledger.remaining(int(e["victim"])))
			"smoke":
				var _id: int = horde.senses.add_sight_blocker(at + Vector3(0.0, 1.6, 0.0), float(e["radius"]), float(e["seconds"]))


func _monster_for(entity: int) -> GSNpcInstance:
	if not GSEntity.is_kind(entity, GSEntity.KIND_NPC):
		return null

	for npc in game.horde.spawner.npcs_near(_reach_at, _reach + 1.0):
		if game.horde.entity_id_for(npc) == entity:
			return npc

	return null


## The players who may stand in a burning fire or in the last blast's reach, lowest id first: the rows gs-sim names, or everybody
## for the script's walk. A superset: gs-weapon measures each one.
func _near_ids() -> Variant:
	if not FcSideLoops.grenades or _reach <= 0.0:
		return game.player_ids()
	var rows := PackedFloat32Array()  # perf-lint: allow alloc once a blast and twice a second for a fire
	_append_reach(rows, _reach_at, _reach)
	for fire: Dictionary in zones._fires:
		_append_reach(rows, fire["position"], maxf(float(fire["radius"]), GSUtilityZones.FIRE_HEIGHT))
	var near: Variant = _zones.near_rows(rows, game.state_table(), true)
	if near == null:
		return game.player_ids()
	var sorted: PackedInt64Array = near
	sorted.sort()
	return sorted


static func _append_reach(rows: PackedFloat32Array, at: Vector3, reach: float) -> void:
	var half := Vector3.ONE * (reach + 0.5)
	FcPlayerZones.append(rows, AABB(at - half, half * 2.0))


func _victims() -> Array:
	var out: Array = []
	for id: int in _near_ids():
		var p: FcPlayer = game.player_for(id)
		if p != null and p.is_alive():
			out.append(GSUtilityZones.victim(id, p.controller.state.position, p.muzzle_position(), p.aim_direction()))

	if GSAddonApi.build_level("gs_npc") >= NPC_LEVEL and game.horde != null and game.horde.spawner != null and _reach > 0.0:
		for npc in game.horde.spawner.npcs_near(_reach_at, _reach):
			var entity: int = game.horde.entity_id_for(npc)
			if entity == 0 or not npc.is_alive():
				continue

			var feet: Vector3 = npc.position()
			var forward := -(npc.node as Node3D).global_transform.basis.z if npc.node is Node3D else Vector3.FORWARD
			out.append(GSUtilityZones.victim(entity, feet, feet + Vector3(0.0, npc.def.eye_height, 0.0), forward))

	return out


## World geometry only: a flash is stopped by a wall, not by someone standing in the way.
func _blocked(from: Vector3, direction: Vector3, dist: float) -> bool:
	return game.combat.trace.ray(from, direction, dist).ok()


## Goes through combat.apply_damage so friendly fire, self damage and armour are the rules every other hit follows.
func _damage(attacker: int, victim: int, amount: float, type: Variant, _weapon: StringName) -> void:
	var hit := GSDamage.make(attacker, victim, amount, game.combat.damage_type(type as StringName))
	hit.tick = game._tick
	var _dealt: GSDamage = game.combat.apply_damage(hit)
