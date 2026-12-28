extends RefCounted
## The loops over the bots' own objects around gs-sim's bot table, and the tick's command table
## (docs/native-server-tick.md): [code]GSSimRosterBots[/code] reads the intents and leaves the commands. A script's
## own arsenal is asked through its methods; a surf pilot of a game's own is asked through its `steer`.

const FcBots := preload("fc_bots.gd")
const FcNativePhases := preload("fc_native_phases.gd")
const FcPaths := preload("fc_paths.gd")
const FcPlayer := preload("fc_player.gd")
const FcSurfPilot := preload("fc_surf_pilot.gd")
const FcPlayerNet := preload("fc_player_net.gd")
const FcWalkTold := preload("fc_walk_told.gd")

## Slots gs-sim is told the kind of; a weapon in a later one counts as a heavy one ([method FcBots._gun_kind]).
const GUN_SLOTS := 64

## Bots pressed here since start, and those without a mind or a body to read.
static var taken: int = 0
static var refused: int = 0
static var _missing := false

var _native: Object = null
## The last surf pilot asked about, and whether its steer is fc_surf.gd's own.
var _surf: FcSurfPilot = null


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
## weapon of a script of its own is asked through its methods.
func _knows_guns() -> void:
	var kinds := PackedInt32Array()
	for slot in GUN_SLOTS:
		kinds.append(FcBots._gun_kind(slot))
	_native.guns([GSWeaponArsenal, GSWeaponSlot, GSWeaponAmmo, GSWeaponDef], kinds, AwWeaponIds.thrown_slot(), FcBots.GUN_CLOSE,
			AwWeaponIds.TAG_SCOPED)
	_native.set_shares(FcBots.RECOIL_CONTROL, GSBotProfile.DEFAULT_PRESET)


## The bots of [param minds] whose net in [param nets] has a player: the net, the player and the mind of each, in order.
func gather(minds: Dictionary, nets: Dictionary, driven: Array[FcPlayerNet], players: Array[FcPlayer], out: Array[FcBots.Mind]) -> void:
	driven.clear()
	players.clear()
	out.clear()
	var native := ready()
	if native != null:
		native.gather(minds, nets, driven, players, out)


## Whether [param surf] steers as fc_surf.gd does, not as a game's own pilot: gs-sim asks once per map.
func stock_surf(surf: Object) -> bool:
	return surf.get_script() == load(FcPaths.rebase("res://game/fc_surf.gd"))  # perf-lint: allow load once per map; needs gs-bot 4, so not preloaded


## Each bot's command pair of [param made] in its net; false when there is nothing to write.
# native-twin: GSSimRosterReads.drive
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
