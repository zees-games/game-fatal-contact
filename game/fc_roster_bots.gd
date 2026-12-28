extends RefCounted
## The loops over the bots' own objects around gs-sim's bot table, and the tick's command table
## (docs/native-server-tick.md): [code]GSSimRosterBots[/code] reads the intents and leaves the commands. What it does not know
## (a script's own arsenal or surf pilot) it hands back untouched to [FcBotCommands].

const FcBots := preload("fc_bots.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcPaths := preload("fc_paths.gd")
const FcPlayer := preload("fc_player.gd")
const FcSurfPilot := preload("fc_surf_pilot.gd")
const FcPlayerNet := preload("fc_player_net.gd")
const FcWalkTold := preload("fc_walk_told.gd")

## What [code]push[/code] left to script for a row: its recoil numbers, else all of it.
const RECOIL := 1
## Slots gs-sim is told the kind of; a bot holding a weapon in a later one stays with script.
const GUN_SLOTS := 16

## Bots pressed here since start, and those handed back to script.
static var taken: int = 0
static var refused: int = 0
static var _missing := false

var _native: Object = null
## The last surf pilot asked about, and whether its steer is fc_surf.gd's own.
var _surf: FcSurfPilot = null
var _stock_surf := false


## The native loops, or null without gs-sim.
func ready() -> Object:
	if _missing:
		return null
	if _native == null:
		if not GSSim.has(&"roster_bots"):
			_missing = true
			return null
		_native = ClassDB.instantiate(&"GSSimRosterBots")
		_knows_guns()
	return _native


## Tells gs-sim which slots hold guns, so that it answers for throws and gun changes too. An arsenal, slot, ammo store or
## weapon of a script of its own stays with [FcBotCommands].
func _knows_guns() -> void:
	var kinds := PackedInt32Array()
	for slot in GUN_SLOTS:
		kinds.append(FcBots._gun_kind(slot))
	_native.guns([GSWeaponArsenal, GSWeaponSlot, GSWeaponAmmo, GSWeaponDef], kinds, AwWeaponIds.thrown_slot(), FcBots.GUN_CLOSE,
			AwWeaponIds.TAG_SCOPED)


## The bots of [param minds] whose net in [param nets] has a player: the net, the player and the mind of each, in order.
func gather(minds: Dictionary, nets: Dictionary, driven: Array[FcPlayerNet], players: Array[FcPlayer], out: Array[FcBots.Mind]) -> void:
	driven.clear()
	players.clear()
	out.clear()
	var native := ready()
	if native != null:
		native.gather(minds, nets, driven, players, out)


## The [param pending] bots' rows of `GSSimBotTable.act`, as `[row, what is left]` pairs for script; null when script reads
## every bot: no library, bots of two worlds, or a surf map whose pilot gs-sim cannot be told of ([method _tells_surf]).
func push(players: Array[FcPlayer], minds: Array[FcBots.Mind], pending: Array[int], tick: int, tick_rate: float) -> Variant:
	var native := ready()
	var world: FcBots.World = minds[pending[0]].t_world if native != null and not pending.is_empty() else null
	var surf: FcSurfPilot = world.surf_at(tick) if world != null else null
	if world == null or not _tells_surf(surf):
		return null
	var steered: int = surf.get(&"steer_usec") if surf != null and GSFrameCost.enabled else 0
	var left: PackedInt32Array = native.push(minds, players, pending, world, world.woken, world.brains, Vector2i(tick, FcBots.GUN_CHECK_EVERY),
			tick_rate, FcBots.coasting_on(), FcBots.recoil_compensation)
	if surf != null and GSFrameCost.enabled:
		GSFrameCost.add_usec(&"surf_pilot", int(surf.get(&"steer_usec")) - steered, "bots' rides")
	var aims: Vector2i = native.tallies()
	FcNativePhases.native_calls[FcNativePhases.BOTS] += aims.x
	FcNativePhases.script_calls[FcNativePhases.BOTS] += aims.y
	taken += aims.x + aims.y
	refused += pending.size() - aims.x - aims.y
	return left


## Tells gs-sim of the map's surf pilot [param surf] (null: no surf map), whose legs it steers in its push. False with a
## pilot whose steer is not fc_surf.gd's own: then that script steers every bot.
func _tells_surf(surf: FcSurfPilot) -> bool:
	if surf == null:
		_native.set_surf(null, false)
		return true
	if surf != _surf:
		_surf = surf
		_stock_surf = surf.get_script() == load(FcPaths.rebase("res://game/fc_surf.gd"))  # perf-lint: allow load once per map; needs gs-bot 4, so not preloaded
	if not _stock_surf:
		return false
	_native.set_surf(surf, not surf.teleports.is_empty())
	return true


## Each bot's command pair of [param made] in its net; false when there is nothing to write.
func drive(driven: Array[FcPlayerNet], made: Array) -> bool:
	var native := ready()
	if native == null or made.size() != driven.size():
		return false
	native.drive(driven, made)
	return true


## Every net's command row into [param out] by player id, and what [FcWalkTold] is told of those that are no bots.
func table(nets: Dictionary, bots: Dictionary, out: Dictionary) -> void:
	var tell := FcWalkTold.to != null
	var native := ready()
	if native == null:
		return
	var told: PackedInt64Array = native.table(nets, out, bots, tell)
	if not told.is_empty():
		FcWalkTold.net_all(told)
