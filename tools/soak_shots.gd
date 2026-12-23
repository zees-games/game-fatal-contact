extends RefCounted
## The soak's shot ledger: for the players with a hook override (`--hooked N`) and for the stock ones, the shots that
## resolved, the rounds that left a magazine and the hits that did damage. The run fails when a group that fired spent
## no rounds or hit nothing, or when a hooked player's override was not called on its alive ticks.

const FcGame := preload("../game/fc_game.gd")
const FcPlayer := preload("../game/fc_player.gd")
const Hooked := preload("soak_hooked_player.gd")

## Of a hooked player's alive ticks, the least share that must reach its override.
const MIN_HOOK_SHARE := 0.95


class Group:
	var shots := 0
	var rounds := 0
	var hits := 0
	var damage := 0.0

	func line() -> String:
		return "shots=%d rounds=%d hits=%d damage=%d" % [shots, rounds, hits, int(damage)]


var hooked := Group.new()
var stock := Group.new()
var alive_ticks := 0

## Player id to its magazine as last seen: slot number, weapon id, rounds.
var _held: Dictionary[int, Array] = {}
var _hooked_ids: Dictionary[int, bool] = {}


func watch(game: FcGame) -> void:
	for player: FcPlayer in game.players():
		if player is Hooked:
			_hooked_ids[player.player_id] = true
	game.combat.shot_resolved.connect(func(shot: GSShot) -> void:
		if not shot.replayed:
			_group(shot.attacker).shots += 1)
	game.hit_confirmed.connect(func(attacker: int, _victim: int, amount: float, _p: Vector3, _h: bool, _l: bool) -> void:
		var group := _group(attacker)
		group.hits += 1
		group.damage += amount)


## Before a tick: the alive hooked players it owes a call to.
func before(game: FcGame) -> void:
	for player: FcPlayer in game.players():
		if player.is_alive() and player is Hooked:
			alive_ticks += 1


## After a tick: rounds gone from the magazine in hand, when it is still the same weapon.
func after(game: FcGame) -> void:
	for player: FcPlayer in game.players():
		var slot: GSWeaponSlot = player.arsenal.current() if player.is_alive() else null
		if slot == null or slot.def == null:
			_held.erase(player.player_id)
			continue
		var was: Array = _held.get(player.player_id, [])
		if not was.is_empty() and was[0] == slot and slot.magazine < was[1]:
			_group(player.player_id).rounds += int(was[1]) - slot.magazine
		_held[player.player_id] = [slot, slot.magazine]


func hook_calls(game: FcGame) -> int:
	var calls := 0
	for player: FcPlayer in game.players():
		if player is Hooked:
			calls += (player as Hooked).hook_calls
	return calls


## Prints both groups; false when shots, ammo or the override did not register.
func report(game: FcGame) -> bool:
	var calls := hook_calls(game)
	print("SOAK_SHOTS hooked: %s calls=%d alive_ticks=%d" % [hooked.line(), calls, alive_ticks])
	print("SOAK_SHOTS stock: %s" % stock.line())
	var ok := hooked.shots > 0 and hooked.rounds > 0 and hooked.hits > 0 and calls >= int(alive_ticks * MIN_HOOK_SHARE)
	if game.players().size() > _hooked_ids.size():
		ok = ok and stock.shots > 0 and stock.rounds > 0 and stock.hits > 0
	print("SOAK_SHOTS %s" % ("ok" if ok else "FAIL"))
	return ok


func _group(id: int) -> Group:
	return hooked if _hooked_ids.has(id) else stock
