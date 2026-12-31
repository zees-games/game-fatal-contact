extends Node

const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcContent := preload("../game/fc_content.gd")
const FcRecoilView := preload("../game/fc_recoil_view.gd")
const KillPov := preload("../game/fc_kill_pov.gd")
const KillPovRecoil := preload("../game/fc_kill_pov_recoil.gd")

## Per-weapon recoil: the game tier of the Gamespice profile gives every firearm a kick, the camera
## climbs with a held trigger and settles after it, the same shots kick the same way twice,
## cl_recoil_view only scales the drawn view, and a killcam replays the killer's kick.

const TICK_RATE := 64
const EXPECTED_SECTIONS := 7
const EXPECTED_CHECKS := 43

## Weapons that must kick at all (everything with a barrel), and those that must not.
const KICKERS: PackedStringArray = [
	"rifle", "carbine", "bullpup", "smg", "machine_pistol", "lmg", "minigun", "pistol", "battle_rifle",
	"burst_rifle", "marksman", "revolver", "derringer", "shotgun", "drum_shotgun", "sniper", "charge_rifle",
	"launcher", "quad_launcher", "grenade_launcher",
]
const STILL: PackedStringArray = ["knife", "beamer", "frag", "sticky", "flash", "smoke", "incendiary"]
## Full-auto firearms: a second of held trigger must climb and wander sideways.
const AUTOS: PackedStringArray = ["rifle", "carbine", "bullpup", "smg", "machine_pistol", "lmg", "minigun"]

var _checks := 0
var _failed := 0
var _entered := 0
var _finished := 0
var _tick := 1
var _feel: GSGameCombatFeel = null


func _ready() -> void:
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _run() -> void:
	_feel = GSGameCombatFeel.new(true, true)
	_test_profiles()
	_test_view()
	await _test_burst()
	await _test_crosshair()
	_test_cvar()
	_test_spray()
	_test_killcam()
	print("")
	print("%d sections entered, %d finished" % [_entered, _finished])
	var ok := _failed == 0 and _entered == EXPECTED_SECTIONS and _finished == EXPECTED_SECTIONS and _checks == EXPECTED_CHECKS
	print("%d checks, %d failed (expected %d)" % [_checks, _failed, EXPECTED_CHECKS])
	get_tree().quit(0 if ok else 1)


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _pitch(def: GSWeaponDef) -> float:
	var b := def.tuning as GSWeaponBallistics
	return b.recoil_pitch if b != null else 0.0


func _test_profiles() -> void:
	_entered += 1
	print("== the game tier gives every weapon its kick")
	var defs := FcContent.weapons()
	var by_id := {}
	for d in defs:
		by_id[String(d.id)] = d
	var missing := PackedStringArray()
	var silent := PackedStringArray()
	for id in KICKERS:
		if not by_id.has(id):
			missing.append(id)
		elif _pitch(by_id[id]) <= 0.0:
			silent.append(id)
	_check(missing.is_empty(), "every firearm is in the catalogue", ",".join(missing))
	_check(silent.is_empty(), "and every one kicks", ",".join(silent))
	var loud := PackedStringArray()
	for id in STILL:
		if by_id.has(id) and _pitch(by_id[id]) > 0.0:
			loud.append(id)
	_check(loud.is_empty(), "melee, beams and grenades do not kick", ",".join(loud))
	_check(is_equal_approx(_pitch(by_id["rifle"]), 0.70), "Fatal Contact's rifle profile (cfg/game/game-fatal-contact) is applied", str(_pitch(by_id["rifle"])))
	_check(_pitch(by_id["rifle"]) > 0.36, "and kicks harder than the pack default")
	_check(_pitch(by_id["sniper"]) > _pitch(by_id["rifle"]) * 3.0, "a sniper kicks far harder than a rifle")
	_check(_pitch(by_id["smg"]) < _pitch(by_id["rifle"]), "an smg kicks less per shot than a rifle")
	var rifle: GSWeaponBallistics = by_id["rifle"].tuning as GSWeaponBallistics
	_check(rifle.recoil_recovery > 0.0 and rifle.recoil_recovery < 6.0, "recovery is slower than the pack default, so a burst climbs", str(rifle.recoil_recovery))
	_check(AwWeaponPack.errors.is_empty(), "no profile failed to load", ",".join(AwWeaponPack.errors))
	_finished += 1


func _outcome(pitch: float, yaw: float) -> GSWeaponOutcome:
	var o := GSWeaponOutcome.new()
	o.recoil = Vector2(pitch, yaw)
	o.recoil_signed = true
	o.recoil_recovery = 3.0
	return o


## The view settled by one frame, as gs-sim's client frame does it: the offset the camera adds.
func _step(view: Object, delta: float, alive := true) -> Vector2:
	return ClassDB.instantiate(&"GSSimFcRecoil").step(view, delta, alive)


func _test_view() -> void:
	_entered += 1
	print("== the camera climbs with a burst and settles")
	FcRecoilView.scale = 1.0
	var v := FcRecoilView.new()
	_check(_step(v, 0.016) == Vector2.ZERO, "a fresh view is still")
	for _i in 10:
		v.kick(_outcome(0.7, 0.1))
		_step(v, 1.0 / 10.0)
	var up := v.offset().x
	_check(up > 1.5, "ten shots climb the view", "%.2f" % up)
	for _i in 120:
		_step(v, 1.0 / 60.0)
	_check(v.offset().length() < 0.01, "and it settles after two seconds", str(v.offset()))
	var a := FcRecoilView.new()
	var b := FcRecoilView.new()
	a.kick(_outcome(2.0, 0.0))
	b.kick(_outcome(2.0, 0.0))
	_step(a, 0.5)
	for _i in 5:
		_step(b, 0.1)
	_check(is_equal_approx(a.offset().x, b.offset().x), "settling is frame-rate independent", "%.4f vs %.4f" % [a.offset().x, b.offset().x])
	a.kick(null)
	a.kick(GSWeaponOutcome.new())
	_check(is_equal_approx(a.offset().x, b.offset().x), "a null or kickless outcome leaves it alone")
	var big := FcRecoilView.new()
	for _i in 100:
		big.kick(_outcome(5.0, 0.0))
	_check(big.offset().x <= big.max_pitch + 0.001, "the climb is capped", str(big.offset().x))
	_step(big, 0.016, false)
	_check(big.offset() == Vector2.ZERO, "dying drops the kick")
	_finished += 1


func _player(id: int) -> FcPlayer:
	var p := FcPlayer.new()
	p.name = "P%d" % id
	p.setup(FcPlayer.Mode.HEADLESS, FcMap.dm_box(), id, "P%d" % id)
	add_child(p)
	p.spawn(Transform3D(Basis(), Vector3(-16.0, 0.05, 6.0)), 0)
	p.give_default_loadout()
	_feel.attach(p.arsenal)
	return p


func _fire(p: FcPlayer, ticks: int) -> Array:
	var kicks: Array = []
	for _i in ticks:
		var w := GSWeaponCommand.new()
		w.buttons = GSWeaponCommand.BUTTON_ATTACK
		var c := GSFpsCommand.new()
		c.yaw = -90.0
		var out := p.simulate_tick(_tick, 1.0 / float(TICK_RATE), c, w)
		_tick += 1
		if out != null and out.recoil != Vector2.ZERO:
			kicks.append(out.recoil)
		await get_tree().physics_frame
	return kicks


func _test_burst() -> void:
	_entered += 1
	print("== a real weapon's burst, predicted twice")
	FcRecoilView.scale = 1.0
	var p1 := _player(21)
	var p2 := _player(22)
	await get_tree().physics_frame
	for _i in 40:
		p1.simulate_tick(_tick, 1.0 / float(TICK_RATE), GSFpsCommand.new(), GSWeaponCommand.new())
		p2.simulate_tick(_tick, 1.0 / float(TICK_RATE), GSFpsCommand.new(), GSWeaponCommand.new())
		_tick += 1
		await get_tree().physics_frame
	var a: Array = await _fire(p1, 90)
	var b: Array = await _fire(p2, 90)
	_check(a.size() >= 8, "a held trigger kicks every shot", str(a.size()))
	_check(a.size() == b.size() and a.hash() == b.hash(), "two simulations of the same shots kick identically (no desync)")
	var view := FcRecoilView.new()
	for k in a:
		var o := _outcome((k as Vector2).x, (k as Vector2).y)
		view.kick(o)
	_check(view.offset().x > 1.0, "the view the burst would draw climbs (undecayed)", "%.2f" % view.offset().x)
	_check(p1.recoil_view.offset() == Vector2.ZERO, "a player with no camera (server, remote) draws no kick of its own")
	var camera := Camera3D.new()
	p1.camera = camera
	p1.add_child(camera)
	var shot := _outcome(1.0, 0.0)
	p1._on_used(shot)
	_check(p1.recoil_view.offset().x > 0.9, "the local player's shot kicks its view")
	p1.recoil_view.clear()
	p1.queue_free()
	p2.queue_free()
	_finished += 1


## Pitch and yaw of [param dir] in degrees, the way the camera is turned (yaw about +Y, pitch up).
func _angles(dir: Vector3) -> Vector2:
	return Vector2(rad_to_deg(asin(clampf(dir.y, -1.0, 1.0))), rad_to_deg(atan2(-dir.x, -dir.z)))


## The owner's footage (fc-hitreg-vertical-1): in a held rifle burst the bullets landed on the chest with the crosshair on the legs. The crosshair is the camera's centre, so the camera's recoil must be the server's bullet offset at every shot:
## the view must draw the whole climb, not 70% of it with the rest left to the weapon pose's spring (a transient, not the pattern).
func _test_crosshair() -> void:
	_entered += 1
	print("== the crosshair is where a held burst's bullets go")
	FcRecoilView.scale = 1.0
	var p := _player(23)
	# The rate the player's sim (and so the server's recoil decay) runs at, which a client's frames add up to.
	var dt := 1.0 / float(FcContent.TICK_RATE)
	var camera := Camera3D.new()
	p.camera = camera
	p.add_child(camera)
	await get_tree().physics_frame
	for _i in 40:
		p.simulate_tick(_tick, dt, GSFpsCommand.new(), GSWeaponCommand.new())
		_tick += 1
		await get_tree().physics_frame
	p.recoil_view.clear()
	var base := Vector2(NAN, NAN)
	var shots := 0
	var worst := Vector2.ZERO
	var climb := 0.0
	for _i in 90:
		# The frame drawn just before this tick's shot: what the player aims with.
		var shown: Vector2 = _step(p.recoil_view, dt)
		var w := GSWeaponCommand.new()
		w.buttons = GSWeaponCommand.BUTTON_ATTACK
		var c := GSFpsCommand.new()
		c.yaw = -90.0
		var out := p.simulate_tick(_tick, dt, c, w)
		_tick += 1
		if out != null and not out.shots.is_empty():
			var at := _angles(out.shots[0].direction)
			if is_nan(base.x):
				base = at
			var bullet := Vector2(at.x - base.x, wrapf(at.y - base.y, -180.0, 180.0))
			worst = Vector2(maxf(worst.x, absf(bullet.x - shown.x)), maxf(worst.y, absf(bullet.y - shown.y)))
			climb = maxf(climb, bullet.x)
			shots += 1
		await get_tree().physics_frame
	_check(shots >= 8, "the held trigger fires a burst", str(shots))
	_check(climb > 1.0, "whose bullets climb", "%.2f" % climb)
	_check(worst.x < 0.05, "the crosshair climbs with them, shot for shot", "worst %.3f deg" % worst.x)
	_check(worst.y < 0.05, "and drifts sideways with them", "worst %.3f deg" % worst.y)
	p.recoil_view.clear()
	p.queue_free()
	_finished += 1


func _test_cvar() -> void:
	_entered += 1
	print("== cl_recoil_view scales or disables the drawn kick")
	var v := FcRecoilView.new()
	v.kick(_outcome(2.0, 0.0))
	FcRecoilView.scale = 0.0
	_check(_step(v, 0.0) == Vector2.ZERO, "0 keeps the crosshair still")
	FcRecoilView.scale = 0.5
	var half: float = _step(v, 0.0).x
	FcRecoilView.scale = 1.0
	var full: float = _step(v, 0.0).x
	_check(is_equal_approx(half * 2.0, full) and full > 1.9, "0.5 halves it", "%.2f %.2f" % [half, full])
	FcRecoilView.scale = 99.0
	_check(_step(v, 0.0).x <= full * 5.01, "and it is capped at 5")
	_check(is_equal_approx(v.offset().x, full), "the underlying kick (what the bullet follows) is not scaled")
	FcRecoilView.scale = 1.0
	var rules := GSWeaponRecoilRules.new()
	_check(rules.get_script().resource_path.ends_with("gs_weapon_recoil_rules.gd") and _feel.recoil != null and _feel.recoil.enabled, "the server's sv_recoil_* rules are on for Fatal Contact")
	_finished += 1


## One second of held trigger through the server's recoil rules: the view's peak climb, the peak sideways
## wander, and what is left a second and a half after release.
func _spray(def: GSWeaponDef) -> Array:
	var b := def.tuning as GSWeaponBallistics
	var view := GSWeaponRecoil.new()
	var state := {}
	var interval := maxi(def.use_interval_ticks, 1)
	var climb := 0.0
	var wander := 0.0
	var tick := 1000
	while tick < 1000 + TICK_RATE:
		var out := GSWeaponOutcome.new()
		var ctx := GSWeaponContext.new()
		ctx.tick = tick
		var _bullet: Variant = _feel.recoil.apply(out, b, state, ctx, def.id, TICK_RATE)
		view.kick_outcome(out)
		view.advance(float(interval) / TICK_RATE)
		climb = maxf(climb, view.offset().x)
		wander = maxf(wander, absf(view.offset().y))
		tick += interval
	view.advance(1.5)
	return [climb, wander, view.offset().length()]


func _test_spray() -> void:
	_entered += 1
	print("== a held second of every firearm (server rules): peak climb, peak sideways, left after 1.5 s")
	var cat := FcContent.weapon_catalogue()
	var sprays := {}
	for id in KICKERS:
		if not cat.has(StringName(id)) or not (cat.get_def(StringName(id)).tuning is GSWeaponBallistics):
			continue
		sprays[id] = _spray(cat.get_def(StringName(id)))
		print("    %-16s climb %5.2f  side %5.2f  left %.3f" % [id, sprays[id][0], sprays[id][1], sprays[id][2]])
	var flat := PackedStringArray()
	var straight := PackedStringArray()
	var stuck := PackedStringArray()
	for id: String in sprays:
		if AUTOS.has(id) and sprays[id][0] < 1.5:
			flat.append(id)
		if AUTOS.has(id) and sprays[id][1] < 0.2:
			straight.append(id)
		if sprays[id][2] > 0.25:
			stuck.append(id)
	_check(flat.is_empty(), "every automatic climbs at least 1.5 degrees in a held second", ",".join(flat))
	_check(straight.is_empty(), "and wanders sideways", ",".join(straight))
	_check(stuck.is_empty(), "every firearm settles after release", ",".join(stuck))
	_check(sprays["rifle"][0] > sprays["smg"][0] and sprays["lmg"][0] > sprays["smg"][0], "a rifle and an lmg climb more than an smg", "%.2f %.2f %.2f" % [sprays["rifle"][0], sprays["lmg"][0], sprays["smg"][0]])
	_finished += 1


func _aux(id: StringName, seq: int, kick: Vector2 = Vector2.ZERO) -> PackedFloat32Array:
	var aux := PackedFloat32Array()
	aux.resize(12)
	aux[KillPov.WEAPON] = float(int(String(id).hash() & 0xFFFFFF))
	aux[KillPov.FIRE_SEQ] = float(seq)
	aux[KillPov.FLAGS] = float(KillPov.GROUNDED | (KillPov.SIGNED if kick != Vector2.ZERO else 0))
	aux[KillPov.KICK_PITCH] = kick.x
	aux[KillPov.KICK_YAW] = kick.y
	return aux


## What the kill screen's frame reads off the kill view, without its gun, arms and HUD.
class KillScreenStub extends Node3D:
	var recoil: RefCounted = null
	var hands: Node3D = null


class HandsStub extends Node3D:
	func aim(_down: bool) -> void:
		pass

	func drive(_look: Vector2, _speed: float, _grounded: bool, _crouched: bool) -> void:
		pass


## One frame of the killer's screen with no new round; how far up it turned [param cam], in degrees.
func _kill_frame(native: Object, screen: Node3D, cam: Camera3D, r: KillPovRecoil, delta: float) -> float:
	cam.rotation = Vector3.ZERO
	native.frame(screen, cam, _aux(&"rifle", int(r._seq)), false, delta)
	return rad_to_deg(cam.rotation.x)


func _test_killcam() -> void:
	_entered += 1
	print("== a killcam replays the killer's kick, shot by shot")
	var r := KillPovRecoil.new()
	r.rules = _feel.recoil
	r.catalogue = FcContent.weapon_catalogue()
	r.tick_rate = TICK_RATE
	_check(GSSimFcKillScreen.recoil_shots(r, &"rifle", _aux(&"rifle", 10), 0.016).is_empty(), "the first frame only learns the fire count")
	var burst: Array = GSSimFcKillScreen.recoil_shots(r, &"rifle", _aux(&"rifle", 13), 0.016)
	_check(burst.size() == 3, "three rounds in one frame are three kicks", str(burst.size()))
	var pitches := PackedFloat32Array()
	for o in burst:
		pitches.append(o.recoil.x)
		r.kick(o)
	for _i in 6:
		for o in GSSimFcKillScreen.recoil_shots(r, &"rifle", _aux(&"rifle", (13 + _i + 1)), 6.0 / TICK_RATE):
			pitches.append(o.recoil.x)
			r.kick(o)
	_check(pitches[0] > 0.0 and pitches[pitches.size() - 1] > pitches[0] and burst[0].recoil_signed, "a mirrored killer (no recorded kick) climbs by the weapon's own pattern", str(pitches))
	# The camera is turned by gs-sim's frame of the killer's screen, which settles the recoil as it goes.
	var screen := KillScreenStub.new()
	screen.recoil = r
	screen.hands = HandsStub.new()
	screen.add_child(screen.hands)
	add_child(screen)
	var cam := Camera3D.new()
	add_child(cam)
	var native: Object = ClassDB.instantiate(&"GSSimFcKillScreen")
	KillPovRecoil.scale = 1.0
	var shown := _kill_frame(native, screen, cam, r, 0.0)
	_check(shown > 1.0, "the replay camera turns with it", str(shown))
	KillPovRecoil.scale = 0.0
	_check(is_zero_approx(_kill_frame(native, screen, cam, r, 0.0)) and r.offset().x > 1.0, "cl_killcam_recoil 0 holds the camera still")
	KillPovRecoil.scale = 1.0
	for _i in 120:
		var _turned := _kill_frame(native, screen, cam, r, 1.0 / 60.0)
	_check(r.offset().length() < 0.05, "and it settles once the trigger is let go", str(r.offset()))
	screen.queue_free()
	cam.queue_free()
	r.clear()
	var _first: Array = GSSimFcKillScreen.recoil_shots(r, &"rifle", _aux(&"rifle", 4095), 0.016)
	_check(GSSimFcKillScreen.recoil_shots(r, &"rifle", _aux(&"rifle", 1), 0.016).size() == 2, "the fire count wraps at 4096")
	_check(GSSimFcKillScreen.recoil_shots(r, &"rifle", _aux(&"rifle", 3000), 0.016).size() == KillPovRecoil.MAX_SHOTS, "a jump replays at most a few rounds")
	var flat := KillPovRecoil.new()
	var _f: Array = GSSimFcKillScreen.recoil_shots(flat, &"rifle", _aux(&"rifle", 1, Vector2(0.9, -0.2)), 0.016)
	var recorded: Array = GSSimFcKillScreen.recoil_shots(flat, &"rifle", _aux(&"rifle", 2, Vector2(0.9, -0.2)), 0.016)
	_check(recorded.size() == 1 and recorded[0].recoil.is_equal_approx(Vector2(0.9, -0.2)), "with no rules the recorded kick is replayed as it was")
	_finished += 1
