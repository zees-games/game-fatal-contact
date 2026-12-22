extends Node

const FcPlayer := preload("fc_player.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## Status effects in Fatal Contact, and the one line that makes them count.
##
## [b]The whole of the integration is `resolver.adjust`.[/b] gs-combat has had that
## seam since it was written — "the extension point for a game mode's own arithmetic: a
## damage boost pickup, a round-start immunity, a mode where the leader takes double" —
## and until now nothing in this game filled it. So an attacker's crit and a victim's
## resistance meet the damage at the one point every hit already goes through: after the
## friendly-fire, falloff and hit-group rules, and before the clamp. A layer that
## scaled damage anywhere else would have to be applied at every damage site, and the
## site somebody forgets is the bug.
##
## [b]Nothing here owns a health value.[/b] gs-effects reports an amount and this
## applies it through [GSHealth], which is what puts an afterburn tick through the same
## armour, the same rules and the same kill feed as a rifle round.
##
## [codeblock]
## var effects := FcEffects.new()
## effects.game = game
## add_child(effects)
## effects.setup()
## effects.apply(&"arena_burning", victim_id, attacker_id)
## [/codeblock]

const CHANNEL := "arena.effects"

## What the map's fire, the plasma splash and a burning barrel all leave behind.
const BURNING := &"arena_burning"

## A damage boost. Fatal Contact's quad, in everything but the name.
const EMPOWERED := &"arena_empowered"

## Faster on your feet, and it is the pickup that changes a fight most.
const HASTE := &"arena_haste"

## Briefly untouchable after a respawn, so a spawn camp is a waste of ammunition.
const PROTECTED := &"arena_protected"

## Slower, from a monster's swipe. The horde's only lasting effect.
const SLOWED := &"arena_slowed"

## A key in [member GSDamage.context] that says an administrator's slay: no effect and no
## spawn-protection ledger may refuse it. See [method adjust_damage].
const ADMIN_KILL := &"arena_admin_kill"
## The map's own max_speed, kept on a player's tunables so a movement effect re-derives from it ([method _apply_movement]).
const BASE_SPEED := &"fc_base_speed"

## Typed as its native base on purpose: a typed reference back to fc_game.gd closes a
## preload cycle, and GDScript never frees the parser trees of scripts in a cycle (CI perf-smoke mem_mb).
var game: Node = null

var manager: GSEffectManager = null
## Whether the manager says when a scale moved (gs-effects' `scales_changed`); without it every player is looked at each tick.
var _told := false
## Who to scale at the next tick, and what the last pass over everybody saw.
var _scale_due: Dictionary[int, bool] = {}
var _writes_seen := -1
var _carriers_seen: Array[int] = []
var _carry_seen := 1.0


func setup() -> GSResult:
	if game == null:
		return GSResult.fail(GSError.CODE_STATE, "FcEffects needs a game.")

	manager = GSEffectManager.new()
	manager.name = "EffectManager"
	manager.authoritative = game.is_authority
	manager.rules = _rules()
	add_child(manager)

	var res := manager.setup(table(game.tick_rate, _protection_ticks()))
	if not res.ok:
		return res.wrap("arena effects")

	manager.damaged.connect(_on_damaged)
	manager.healed.connect(_on_healed)
	_told = manager.has_signal(&"scales_changed")
	if _told:
		var _c := manager.connect(&"scales_changed", _on_scales_changed)

	_bind_combat()

	# **A map change builds a NEW combat manager and a new resolver**, so the hook
	# above is on an object that is about to be freed. Without this the effects layer
	# keeps running, keeps expiring, keeps reporting burn damage — and stops scaling a
	# single hit, silently, from the first changelevel onwards. That is this family's
	# most repeated shape exactly: a value produced correctly and consumed by nothing.
	if not game.map_changed.is_connected(_on_map_changed):
		game.map_changed.connect(_on_map_changed)

	return GSResult.success(null)


## Put the per-hit hook back on whatever resolver is current.
##
## Called at setup and on each map change, so the WARN below is on an edge rather than
## on every hit: without the hook, spawn protection's two records here and every damage
## scale stop applying to hits while the effects themselves carry on ticking — the
## failure mode the note in [method setup] describes, and one nothing else would show.
func _bind_combat() -> void:
	if game.combat == null or game.combat.resolver == null:
		GSLog.warn(CHANNEL, "no combat resolver to hook; hits ignore spawn protection and damage effects", {
			"map": String(game.map.id) if game.map != null else "",
		})
		return
	game.combat.resolver.adjust = adjust_damage
	GSLog.debug(CHANNEL, "the per-hit hook is on the current resolver")


func _on_map_changed(_map: FcMap) -> void:
	_bind_combat()


func _rules() -> GSEffectRules:
	var rules := GSEffectRules.new()
	# No incapacitation in a deathmatch: a player at zero health respawns in two
	# seconds and being down instead would be a different game. game-playlot's
	# co-operative wave mode is where that belongs.
	rules.downed_enabled = false
	rules.temp_decay_per_tick = 0.15
	rules.temp_grace_ticks = game.tick_rate
	return rules


## Every effect Fatal Contact has, at one tick rate.
##
## [b]Built from the rate rather than exported at one.[/b] A server runs at
## `sv_tickrate` and a client at whatever it exported; an effect table with 640 written
## into it is ten seconds on one and five on the other, which is Airdrift's
## 128-against-60 bug in a different subsystem.
## How long `PROTECTED` lasts, from the mode rather than from a constant.
##
## The table used to carry two seconds. A free-for-all's `spawn_protection_sec` is 1.5
## and the horde's is 2.5, so the effect disagreed with [GSHealth] and with gs-spawn in
## every mode — in one direction in some and the other in the rest. Falls back to the old
## two seconds when there is no match to ask, which is what a self-test that builds the
## table alone gets.
func _protection_ticks() -> int:
	if game == null or game.match_node == null:
		return 2 * game.tick_rate if game != null else 0

	return game.match_node.spawn_protection_ticks()


static func table(rate: int, protection_ticks: int = 0) -> Array[GSEffectDef]:
	var burning := GSEffectDef.burning(BURNING, 4.0, 6 * rate)
	burning.tick_interval = rate / 2
	burning.damage_type = &"fire"
	burning.display_name = "Burning"
	burning.label = "FIRE"

	var empowered := GSEffectDef.damage_buff(EMPOWERED, 1.5, 20 * rate)
	empowered.display_name = "Empowered"
	empowered.label = "DMG"

	var haste := GSEffectDef.speed(HASTE, 1.35, 20 * rate)
	haste.display_name = "Haste"
	haste.label = "SPD"

	# Spawn protection as an effect rather than as GSHealth's own flag, because this
	# one has to stop the player CAPTURING as well: standing on a point, untouchable,
	# is not a fight anybody can have. gs-objective's may_capture_fn is why.
	var protected := GSEffectDef.invulnerability(
		PROTECTED, protection_ticks if protection_ticks > 0 else 2 * rate
	)
	protected.display_name = "Protected"
	protected.label = "INV"

	var slowed := GSEffectDef.speed(SLOWED, 0.7, 3 * rate)
	slowed.display_name = "Slowed"
	slowed.label = "SLOW"
	slowed.tags = PackedStringArray(["debuff"])

	return [burning, empowered, haste, protected, slowed]


# --- The seam ---------------------------------------------------------------

## gs-combat's per-hit hook. Mutates the damage in place, or refuses it.
func adjust_damage(damage: GSDamage) -> void:
	if manager == null or damage == null:
		return

	# [b]An administrator's slay is not a hit, and nothing here may veto it.[/b]
	# `FcModTools.slay` switched god, buddha and `GSHealth`'s own spawn window off for
	# the one event — and then this function refused it anyway, because spawn protection
	# is three records and two of them are here: the `PROTECTED` effect and gs-spawn's
	# ledger. So a slay inside the first second and a half of a life answered "The slay
	# was refused: invulnerable", which is exactly the spawn-camping griefer an admin
	# reaches for slay to stop. Found writing headless_admin's blind-and-beacon section,
	# which slays a player who had just respawned.
	if bool(damage.context.get(ADMIN_KILL, false)):
		return

	# A player whose client is still behind its loading cover froze itself and cannot see: no
	# weapon, monster, map volume or fall may hurt it, and so nobody dies behind a cover and
	# no round loses a player who never saw it begin. Here because this is the one hook every
	# path to `apply_damage` runs through; after the slay above, which is the operator's.
	if not game.can_be_harmed(damage.victim):
		damage.refuse("loading")
		GSLog.debug(CHANNEL, "a hit was refused", {
			"why": "loading", "attacker": damage.attacker, "victim": damage.victim,
		})
		return

	# [b]Warmup is the time everybody gets to arrive.[/b] A player who loads slowly, or on a slower link, is
	# standing in the arena while the rest of the room is shooting: nothing hurts anybody until the countdown starts.
	if game.match_node != null and game.match_node.state == GSMatch.State.WARMUP:
		damage.refuse("warmup")
		return

	if manager.is_invulnerable(damage.victim):
		damage.refuse("invulnerable")
		GSLog.debug(CHANNEL, "a hit was refused", {
			"why": "invulnerable", "attacker": damage.attacker, "victim": damage.victim,
		})
		return

	# [b]gs-spawn's ledger, asked here because this is the one hook there is.[/b]
	# `GSDamageResolver.adjust` is a single callable and this class owns it, so a second
	# subsystem that wants a veto is a line in this function rather than a second hook —
	# and a veto applied anywhere else is one applied at some damage sites and not
	# others, which is the bug this class's own documentation opens with.
	#
	# It agrees with the two gates above it by construction rather than by luck:
	# `FcPlayerStack.refresh_spawn_rules` takes the same `spawn_protection_sec` the
	# `PROTECTED` effect below is built from and [GSHealth] is given.
	if game.player_stack != null and game.player_stack.blocks_damage(
		str(damage.attacker), str(damage.victim), damage.tick, damage.is_world_damage()
	):
		damage.refuse("spawn protection")
		GSLog.debug(CHANNEL, "a hit was refused", {
			"why": "spawn protection", "attacker": damage.attacker, "victim": damage.victim,
		})
		return

	var dealt := manager.damage_dealt_scale(damage.attacker)
	var taken := manager.damage_taken_scale(damage.victim)
	var scale := dealt * taken

	if is_equal_approx(scale, 1.0):
		return

	damage.scale_by(scale, "effects")


## Whether an entity may capture an objective. Handed to [GSObjectivePresence].
func may_capture(entity: int) -> bool:
	return manager == null or manager.may_capture(entity)


func move_scale(entity: int) -> float:
	return manager.move_speed_scale(entity) if manager != null else 1.0


# --- Applying ----------------------------------------------------------------

func apply(id: StringName, entity: int, source: int = 0) -> GSResult:
	if manager == null:
		return GSResult.fail(GSError.CODE_STATE, "Effects are not set up.")
	return manager.apply(id, entity, source)


func remove(id: StringName, entity: int) -> void:
	if manager == null:
		return
	var _res := manager.remove(id, entity)


func has(id: StringName, entity: int) -> bool:
	return manager != null and manager.has(entity, id)


func tick(_delta: float) -> void:
	if manager == null:
		return
	# Sub-spans of the sim host's w_effects (`--sim_sections 2`).
	var t_lap := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	manager.advance(game.current_tick())
	if t_lap != 0: t_lap = FcFrameProbe.lap(&"ef_advance", t_lap)
	_apply_movement()
	if t_lap != 0: t_lap = FcFrameProbe.lap(&"ef_move", t_lap)


## Movement effects reach the controller through its tunables.
##
## Only for those something changed for ([member _scale_due]); everybody again when tunables were written or a flag changed hands.
## [b]Re-applied from a base rather than multiplied in place.[/b] Scaling the
## live value each tick compounds — a 0.7 slow becomes 0.49 after two ticks and 0.0000
## after fifty — and the player then stops dead with every number about the effect
## correct. The base is the map's own tunables and the scale is re-derived from
## scratch, which is the only arrangement that survives an effect expiring.
func _apply_movement() -> void:
	# The carriers found once a tick from the flags, where a speed_scale per player made a str(id) and walked the set.
	var carriers: Array[int] = []
	var carry := 1.0
	if game.objectives != null and game.objectives.ctf != null:
		carriers = game.objectives.carrier_ids()
		carry = game.objectives.ctf.rules.carrier_speed
	if _told and FcSideLoops.effect_events and _writes_seen == FcSideLoops.speed_writes \
			and carry == _carry_seen and carriers == _carriers_seen:
		for id in _scale_due:
			_scale_speed(id, carry if carriers.has(id) else 1.0)
	else:
		for id in game.player_ids():
			_scale_speed(id, carry if carriers.has(id) else 1.0)
		_writes_seen = FcSideLoops.speed_writes
		_carry_seen = carry
		_carriers_seen = carriers
	_scale_due.clear()


func _on_scales_changed(entity: int) -> void:
	_scale_due[entity] = true


func _scale_speed(id: int, carry: float) -> void:
	var player: FcPlayer = game.player_for(id)
	if player == null or player.controller == null:
		return
	var tunables := player.controller.tunables
	if tunables == null:
		return
	# A non-null default: Object.get_meta's default parameter IS null, so passing null is passing nothing, and the
	# engine then pushes "the object does not have any 'meta' values with the key" once per player per tick.
	var base := float(tunables.get_meta(BASE_SPEED, -1.0))
	if base < 0.0:
		base = tunables.max_speed
		tunables.set_meta(BASE_SPEED, base)
	# Written only when it moves: every write bumps the tunables' revision, which drops the motor's cached native
	# settings (two arrays rebuilt per player per tick when this assigned the same value every tick).
	var speed := base * (manager.move_speed_scale(id) * carry)
	if tunables.max_speed != speed:
		tunables.max_speed = speed


func _on_damaged(entity: int, amount: float, type: StringName, source: int) -> void:
	if game.combat == null:
		return
	var health: GSHealth = game.combat.health_of(entity)
	if health == null:
		return

	var damage_type: GSDamageType = game.combat.damage_type(type)
	if damage_type == null:
		damage_type = GSDamageType.new()
		damage_type.id = type

	# `damage.tick` is set explicitly, and it is not decoration: GSHealth refuses
	# anything at or before invulnerable_until_tick, and a GSDamage starts at tick 0 —
	# so an unstamped event is refused on every player for ever, silently. This family
	# found that one in game-playlot's Fatal Contact on its very first hit.
	var damage := GSDamage.make(source, entity, amount, damage_type)
	damage.tick = game.current_tick()
	var applied := health.apply(damage)

	if applied != null and applied.lethal:
		game.combat.entity_killed.emit(entity, applied)


func _on_healed(entity: int, amount: float, overheal: bool, _source: int) -> void:
	if game.combat == null:
		return
	var health: GSHealth = game.combat.health_of(entity)
	if health == null:
		return
	var _got := health.heal(amount)
	if overheal:
		var _temp := manager.grant_temp(entity, amount)


# --- What the game reports ----------------------------------------------------

func on_death(entity: int) -> void:
	if manager != null:
		manager.on_death(entity)


func on_spawn(entity: int) -> void:
	if manager == null:
		return
	manager.on_death(entity)  # clears whatever survived the round
	manager.stand_up(entity, true)

	# The live rule, not the table's: the effect was defined once at setup with the duration then, so a
	# `spawn_protection_sec` changed since (a config key, a mode, a test) left the effect at the old length,
	# and 0 (no protection) fell back to two seconds here while the other two records gave none.
	var ticks: int = _protection_ticks() if game.match_node != null else 2 * game.tick_rate
	if game.match_node != null and ticks <= 0:
		return
	var def := manager.definition(PROTECTED)
	if def != null:
		def.duration_ticks = ticks
	var res := manager.apply(PROTECTED, entity, entity)

	# A respawn without its protection is a spawn camp the server promised to stop.
	if not res.ok:
		GSLog.warn(CHANNEL, "a respawn was not given spawn protection", {
			"entity": entity, "why": res.error.message,
		})


func on_round_reset() -> void:
	if manager != null:
		manager.on_round_reset()


func forget(entity: int) -> void:
	if manager != null:
		manager.forget(entity)


func describe() -> Dictionary:
	return manager.describe() if manager != null else {}


func describe_lines() -> PackedStringArray:
	if manager == null:
		return PackedStringArray(["effects: not set up"])
	return manager.describe_lines()
