extends GSGameCheckSuite

const FcContent := preload("../game/fc_content.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcModule := preload("../game/fc_module.gd")
const FcPlayer := preload("../game/fc_player.gd")
const NativeShot := preload("res://addons/gs_weapon/behaviour/gs_weapon_hitscan_native_shot.gd")

## `sv_native_fire`: every hitscan gun of the pack, on a real player's arsenal (its recoil and spread rules), fires the
## same shots with one gs-sim call (1) as with the calls it replaces (0): cone, direction, pellets, kick, spread state and
## shown cone, bit for bit. The switch is turned through the cvar. Fails when the library has no `fire`.

const TICK_RATE := 66
const TICKS := 1200
const CVAR := "sv_native_fire"
const SECTIONS := 1
const CHECKS := 7

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: a hitscan use in one gs-sim call against the calls it replaces")
	await _fire_section()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _fire_section() -> void:
	_entered += 1
	_check(ClassDB.class_has_method(&"GSSimWeaponSpread", &"fire"), "the library has GSSimWeaponSpread.fire")
	var was: bool = GSWeaponHitscan.native_fire
	var console := GSConsole.new()
	add_child(console)
	var module := FcModule.new()
	module.console = console
	module._add_players_pass_cvars()
	console.set_cvar(CVAR, "0")
	var off: bool = GSWeaponHitscan.native_fire
	console.set_cvar(CVAR, "1")
	_check(not off and GSWeaponHitscan.native_fire, "%s turns the one-call use off and on" % CVAR)

	var game := FcGame.new()
	game.name = "Arena_fire"
	game.tick_rate = TICK_RATE
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	var made := game.add_player(100, "P0")
	var player: FcPlayer = made.value if made.ok else null
	_check(player != null and player.arsenal != null and GSWeaponRecoilRules.of(player.arsenal) != null, "a player's arsenal has the game's recoil rules")

	var guns := 0
	var uses := 0
	var whole := 0
	var pellets := 0
	var missed: PackedStringArray = []
	var first := ""
	if player != null and player.arsenal != null:
		for def: GSWeaponDef in FcContent.weapons():
			var a := player.arsenal.catalogue.instantiate(def.id, player.arsenal)
			var b := player.arsenal.catalogue.instantiate(def.id, player.arsenal)
			if not (a.ok and b.ok and a.value is GSWeaponHitscan and b.value is GSWeaponHitscan):
				continue
			guns += 1
			var ran := _fire_gun(console, a.value, b.value, guns)
			uses += ran[0]
			whole += ran[1]
			pellets += ran[2]
			if ran[1] == 0:
				missed.append(String(def.id))
			if first == "" and ran[3] != "":
				first = "%s %s" % [def.id, ran[3]]
	print("FIRE: %d guns, %d shots, %d whole, %d pellets, no whole use: %s" % [guns, uses, whole, pellets, missed])
	_check(guns >= 10 and uses > guns * 50, "the pack's hitscan guns were fired (%d guns, %d shots)" % [guns, uses])
	_check(pellets > uses, "guns with several pellets were among them (%d pellets)" % pellets)
	_check(guns > 0 and whole == uses, "with the cvar on every shot was one gs-sim call", "%d of %d, none for %s" % [whole, uses, missed])
	_check(uses > 0 and first == "", "both sides fire the same shots and leave the same state, bit for bit", first)

	console.set_cvar(CVAR, "1")
	GSWeaponHitscan.native_fire = was
	module.free()
	console.queue_free()
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


## Twins of one gun through the same seeded ticks, [param off] with the cvar at 0 and [param on] at 1:
## [shots, shots that were one gs-sim call, pellets, first difference or ""].
func _fire_gun(console: GSConsole, off: GSWeaponHitscan, on: GSWeaponHitscan, seed_value: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7300 + seed_value
	var ctx := GSWeaponContext.new()
	ctx.entity = 100
	ctx.authority = true
	var next_use := 0
	var uses := 0
	var whole := 0
	var pellets := 0
	var first := ""
	for t in TICKS:
		ctx.tick = t
		if rng.randf() < 0.05:
			ctx.speed = 0.0 if rng.randf() < 0.4 else rng.randf_range(0.3, 9.0)
			ctx.airborne = rng.randf() < 0.2
			ctx.crouched = rng.randf() < 0.3
			ctx.sliding = rng.randf() < 0.1
			ctx.sprinting = rng.randf() < 0.1
			ctx.aiming = rng.randf() < 0.4
			ctx.hurt_tick = t if rng.randf() < 0.2 else -1
		off._tick(ctx)
		on._tick(ctx)
		# Bursts at the gun's own rate with pauses, so the cone and the kick both build and settle.
		if t >= next_use:
			next_use = t + maxi(1, off.def.use_interval_ticks if rng.randf() < 0.9 else rng.randi_range(20, 60))
			ctx.index = uses
			ctx.origin = Vector3(rng.randf_range(-50.0, 50.0), rng.randf_range(0.0, 5.0), rng.randf_range(-50.0, 50.0))
			ctx.direction = Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.6, 0.6), rng.randf_range(0.1, 1.0)).normalized()
			console.set_cvar(CVAR, "0")
			var want := off.use(ctx)
			console.set_cvar(CVAR, "1")
			var got := on.use(ctx)
			uses += 1
			if on._native != null and on._plain_hitscan() and NativeShot.can_fire(on._native):
				whole += 1
			for shot in got.shots:
				pellets += shot.pellets.size()
			if first == "":
				first = _shots_diff(want, got)
		if first == "" and (off._shown != on._shown or not _same_state(off.state, on.state)):
			first = "state %s %s and %s %s" % [off._shown, off.state, on._shown, on.state]
		if first != "":
			return [uses, whole, pellets, "tick %d: %s" % [t, first]]
	return [uses, whole, pellets, ""]


## "" when two uses fired the same shots with the same kick, else the first difference.
static func _shots_diff(want: GSWeaponOutcome, got: GSWeaponOutcome) -> String:
	if want.shots.size() != got.shots.size() or want.shots.is_empty():
		return "shots %d and %d" % [want.shots.size(), got.shots.size()]
	if want.recoil != got.recoil or want.recoil_recovery != got.recoil_recovery or want.recoil_signed != got.recoil_signed:
		return "recoil %s %s and %s %s" % [want.recoil, want.recoil_recovery, got.recoil, got.recoil_recovery]
	for i in want.shots.size():
		var a := want.shots[i]
		var b := got.shots[i]
		if a.spread != b.spread or a.direction != b.direction or a.pellets != b.pellets or a.damage != b.damage:
			return "shot %s %s %s and %s %s %s" % [a.spread, a.direction, a.pellets, b.spread, b.direction, b.pellets]
	return ""


static func _same_state(want: Dictionary, got: Dictionary) -> bool:
	if want.size() != got.size():
		return false
	for k: Variant in want:
		if not got.has(k) or typeof(want[k]) != typeof(got[k]) or want[k] != got[k]:
			return false
	return true
