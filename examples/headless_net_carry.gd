extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcContent := preload("../game/fc_content.gd")
const FcPlayerNet := preload("../game/fc_player_net.gd")

## The carry mask a pull writes (kept by gs-sim until the arsenal changes) equals FcContent.carry_mask over seeded carried sets.

const SEED := 6161

var _checks := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _check(condition: bool, what: String, detail := "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _run() -> void:
	print("FC — net carry: the kept mask is the walked one")
	var game := FcGame.new()
	game.name = "G"
	game.tick_rate = 64
	game.headless = true
	game.register_service = false
	game.mode = FcMode.team_deathmatch()
	add_child(game)
	_check(game.setup(FcMap.dm_atrium()).ok, "a game sets up")
	game.start(0)
	var _a := game.add_player(31, "A")
	game.tick({})
	var player := game.player_for(31)
	var arsenal: GSWeaponArsenal = player.arsenal
	_check(arsenal != null and not arsenal._slots.is_empty(),
			"the player has an armed arsenal")
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var carry_wrong := _carry_wrong(player, rng)
	_check(carry_wrong == 0, "the kept carry mask equals FcContent.carry_mask through gives and takes", "%d wrong" % carry_wrong)
	var expected := 3
	var ok := _failed == 0 and _checks == expected
	print("%d checks, %d failed (expected %d)" % [_checks, _failed, expected])
	get_tree().quit(0 if ok else 1)


## How many pulls write another carry mask than the walk, over seeded carried sets each pulled twice (the second from
## the kept words).
func _carry_wrong(player: Object, rng: RandomNumberGenerator) -> int:
	var arsenal: GSWeaponArsenal = player.arsenal
	var net := FcPlayerNet.new()
	net.player = player
	var full := FcContent.carry_mask(arsenal)
	var all := (1 << FcContent.carry_bits()) - 1
	var wrong := 0
	for _i in 400:
		FcContent.apply_carry(arsenal, (rng.randi() | (rng.randi() << 32)) & all)
		for _read in 2:
			net.net_carry = -7
			net.pull()
			if net.net_carry != FcContent.carry_mask_by_id(arsenal):
				wrong += 1
	FcContent.apply_carry(arsenal, full)
	net.pull()
	if net.net_carry != full:
		wrong += 1
	net.free()
	return wrong
