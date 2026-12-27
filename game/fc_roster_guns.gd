extends RefCounted
## The roster loops around `GSSimWorld.turns` in gs-sim (docs/native-server-tick.md): [code]GSSimRosterGuns[/code] reads and
## ends the players' weapon turns.

const FcGame := preload("fc_game.gd")

## Flags of [code]look[/code]: a state a script wrote, other sprint rules than the first player's, a weapon its client fired.
const DIRTY := 1
const OTHER_RULES := 2
const FIRED := 4

## Turns ended here since start.
static var ended: int = 0

const HEALTH_HOOKS: PackedStringArray = ["is_protected"]
const ARSENAL_HOOKS: PackedStringArray = ["current_slot"]
## What gs-sim answers for when it also ends the turns of the spawn protected ([method finish]).
const GAME_HOOKS: PackedStringArray = ["_note_protected_action", "_post_outcome"]
## Flags of [code]throwers[/code]: the throwable is up, its last throw's trigger is still down.
const IN_HAND := 1
const LATCHED := 2
## Flags of [code]behind[/code]: alive and written by a script, alive without a motor row, dead.
const WRITTEN := 1
const NO_ROW := 2
const DEAD := 4

var _native: Object = null


## The native loops.
func ready() -> Object:
	if _native == null:
		_native = ClassDB.instantiate(&"GSSimRosterGuns")
		_native.setup(is_plain)
	return _native


## Ends the unused turns of [param ordered] and returns the indices a script has to. With the stock game rules the spawn protected are among them and their protection is noted, as the game's own two hooks do.
func finish(owner: Node, ids: PackedInt64Array, ordered: Array, moves: Array, tick: int, by_script: Dictionary, outcomes: Dictionary) -> PackedInt32Array:
	var game := owner as FcGame
	if game == null or not _guards(game):
		return ready().finish(ids, ordered, tick, by_script, outcomes)
	var left: PackedInt32Array = ready().finish_guarded(ids, ordered, moves, tick, by_script, outcomes)
	var config := game.config
	var over: PackedInt64Array = _native.note_guarded(game._protect_anchor, tick, config.spawn_protection_break,
		config.spawn_protection_move_feet * FcGame.FEET_TO_METRES, config.spawn_protection_bubble)
	for id in over:
		game.end_spawn_protection(id)
		var player := game.player_for(id)
		player.invulnerable_view = player.health.is_protected(tick)
	return left


func _guards(game: FcGame) -> bool:
	return not game.shot_debug and not GSNativeHooks.overridden(game, FcGame, GAME_HOOKS, "roster guns")


func clear() -> void:
	if _native != null:
		_native.clear()


## Whether [param player] is protected as the stock health has it.
static func is_plain(player: Object) -> bool:
	return not GSNativeHooks.overridden(player.health, GSHealth, HEALTH_HOOKS, "roster guns")


## Whether [param arsenal] names its slot as the stock one does.
static func is_stock_arsenal(arsenal: Object) -> bool:
	return not GSNativeHooks.overridden(arsenal, GSWeaponArsenal, ARSENAL_HOOKS, "roster guns")
