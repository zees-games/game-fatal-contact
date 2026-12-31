extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcAttach := preload("../game/fc_attach.gd")
const FcRocketJump := preload("../game/fc_rocket_jump.gd")
const FcProjectileView := preload("../game/fc_projectile_view.gd")
const FcProjectiles := preload("../game/fc_projectiles.gd")
const FcClientFrame := preload("../game/fc_client_frame_presentation.gd")

## The launchers and grenades of fc-weapons level 27 through the whole FC game: the single-missile launcher's one-missile tube and bigger blast under `sv_rocket_*`, grenades bouncing off the floor under `sv_grenade_*` (a sticky still sticks), the Rocketjump warhead's damage cut and self-throw (a plain missile hurts and does not throw), each launcher drawn with its own missile, and the loadout menu's Warhead row.
## [codeblock] godot --headless --path . res://examples/headless_rockets.tscn [/codeblock]

const TICK_RATE := 64
const EXPECTED_SECTIONS := 7
const EXPECTED_CHECKS := 69

var _checks := 0
var _failed := 0
var _entered := 0
var _skipped := 0
var _finished := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _run() -> void:
	_check(FcRocketJump.supported(), "fc-weapons is at the level the rockets need", str(GSAddonApi.build_level("fc_weapons")))

	var game := FcGame.new()
	game.name = "G"
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = FcMode.team_deathmatch()
	add_child(game)
	var ready := game.setup(FcMap.dm_atrium())
	_check(ready.ok, "a team game sets up", str(ready.error))
	# No warmup or countdown: the countdown holds everybody still and unhurtable.
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.start(0)

	for i in 2:
		var _added := game.add_player(10 + i, "P%d" % i)
	game.tick({})

	_test_rules(game)
	await _test_grenades(game)
	await _test_rocketjump(game, 10, 11)
	await _test_no_self_burst(game, 10)
	await _test_launcher_reload(game, 11)
	_test_view_and_menu(game)
	await _test_hull(game)

	print("")
	print("%d sections entered, %d finished" % [_entered, _finished])
	var ok := _failed == 0 and _entered == EXPECTED_SECTIONS and _finished == EXPECTED_SECTIONS and _checks + _skipped == EXPECTED_CHECKS
	print("%d checks, %d failed (expected %d)" % [_checks, _failed, EXPECTED_CHECKS])
	get_tree().quit(0 if ok else 1)


func _splash_radius(def: GSWeaponDef) -> float:
	var b := def.tuning as GSWeaponBallistics if def != null else null
	return b.splash_radius if b != null else -1.0


## Owner batch items 2 and 10: one missile with a bigger blast than the quad, and the warhead's cut, both cvars.
func _test_rules(game: FcGame) -> void:
	_entered += 1
	print("rules")
	var rules: RefCounted = game.rocket_rules
	var catalogue := FcPlayer.weapon_catalogue()
	var single := catalogue.get_def(&"launcher")
	var quad := catalogue.get_def(&"quad_launcher")

	_check(rules != null, "the game holds the sv_rocket rules")
	_check(single != null and single.magazine == 1, "the single-missile launcher fires one missile per load", str(single.magazine if single else -1))
	_check(_splash_radius(single) > _splash_radius(quad), "its blast is bigger than the quad launcher's", "%s > %s" % [_splash_radius(single), _splash_radius(quad)])

	_check(bool(rules.call(&"set_cvar", "sv_rocket_launcher_splash_radius", "7")), "sv_rocket_launcher_splash_radius is a cvar of the rules")
	game.apply_rocket_rules()
	_check(is_equal_approx(_splash_radius(catalogue.get_def(&"launcher")), 7.0), "a change reaches the shared catalogue", str(_splash_radius(catalogue.get_def(&"launcher"))))
	var _back: bool = rules.call(&"set_cvar", "sv_rocket_launcher_splash_radius", "5.5")
	game.apply_rocket_rules()

	var warhead := FcAttach.catalogue().get_attachment(FcRocketJump.ATTACHMENT)
	_check(warhead != null and is_equal_approx(float(warhead.scale.get("damage", 0.0)), 0.4), "the Rocketjump warhead cuts damage to 0.4", str(warhead.scale if warhead else {}))
	var _cut: bool = rules.call(&"set_cvar", "sv_rocket_jump_damage_scale", "0.25")
	game.apply_rocket_rules()
	_check(is_equal_approx(float(warhead.scale.get("splash_damage", 0.0)), 0.25), "sv_rocket_jump_damage_scale re-cuts the warhead", str(warhead.scale))
	_cut = rules.call(&"set_cvar", "sv_rocket_jump_damage_scale", "0.4")
	game.apply_rocket_rules()

	var fitted := _rocketjump_def()
	_check(bool(fitted.params.get(FcRocketJump.PARAM, false)), "the fitted launcher carries the warhead")
	var base_splash := (single.tuning as GSWeaponBallistics).splash_damage
	var cut_splash := (fitted.tuning as GSWeaponBallistics).splash_damage
	_check(is_equal_approx(cut_splash, base_splash * 0.4), "and its blast does 0.4 of the plain one", "%s of %s" % [cut_splash, base_splash])
	_finished += 1


func _rocketjump_def() -> GSWeaponDef:
	var fitting := GSWeaponFitting.make(&"launcher")
	fitting.fit(&"warhead", FcRocketJump.ATTACHMENT)
	var made := FcAttach.catalogue().apply(FcPlayer.weapon_catalogue().get_def(&"launcher"), fitting)
	return made.value as GSWeaponDef if made.ok else null


## A thrown grenade and a rocket are drawn leaving the shooter's hand and muzzle, one node each; the fuse light is dark until
## the grenade has left the hand (lit at the eye it flooded the view), and a rocket reports its launch for the backblast.
func _test_muzzle_start(game: FcGame) -> void:
	var hand := Vector3(0.4, 29.6, -0.5)
	var view := FcProjectileView.new()
	add_child(view)
	view.projectiles = game.projectiles
	view.muzzle_of = func(_id: int) -> Variant: return hand
	var eye := Camera3D.new()
	add_child(eye)
	eye.global_position = Vector3(0.0, 30.0, 0.0)
	eye.make_current()
	var launches: Array = []
	view.launched.connect(func(at: Vector3, dir: Vector3, id: StringName) -> void: launches.append([at, dir, id]))
	var nodes := {}
	view.present(1.0 / 60.0)
	var before := view.drawn_count()

	for id: StringName in [&"frag", &"launcher"]:
		var spawn := GSWeaponSpawn.new()
		spawn.id = id
		spawn.origin = Vector3(0.0, 30.0, 0.0)
		spawn.velocity = Vector3(0.0, 0.0, -10.0)
		spawn.fuse_ticks = TICK_RATE * 10 if id == &"frag" else 0
		spawn.owner_entity = 7
		spawn.tick = game.current_tick()
		game.projectiles.launch(spawn)
		view.present(1.0 / 60.0)
		nodes[id] = view.get_child(view.get_child_count() - 1)

	_check(view.drawn_count() - before == 2, "one node per projectile, so one grenade is drawn", str(view.drawn_count()))
	var frag_node: Node3D = nodes[&"frag"]
	var frag_light := frag_node.get_node_or_null(^"Fuse") as Light3D
	_check(frag_node.global_position.distance_to(hand) < 0.05, "a thrown frag starts at the hand, not the crosshair", str(frag_node.global_position))
	_check(frag_light != null and not frag_light.visible, "its fuse light is dark while it leaves the hand")
	_check(launches.any(func(l: Array) -> bool: return l[2] == &"launcher" and (l[1] as Vector3).is_equal_approx(Vector3(0, 0, -1)) and (l[0] as Vector3).is_equal_approx(hand)), "a rocket reports its launch at the muzzle", str(launches))
	_check((nodes[&"launcher"] as Node3D).global_position.distance_to(hand) < 0.05, "a rocket starts at the muzzle")
	_check(not (nodes[&"launcher"] as Node3D).visible and frag_node.visible, "your own rocket is not drawn at the eye, where its nozzle and flame filled half the screen; a frag is")
	view.present(0.5)
	_check((nodes[&"launcher"] as Node3D).visible, "the rocket is drawn once it has left the gun")
	_check(frag_light.visible, "the fuse light comes on once the grenade has left the hand")
	_check(frag_node.global_position.distance_to(hand) > 0.3, "and the frag has moved off the hand onto its path", str(frag_node.global_position))
	view.queue_free()
	eye.queue_free()
	_test_gun_muzzle()


## A launch starts at the gun the camera sees: the view model's muzzle in first person, the held gun's in third person
## (the view model is hidden at the eye there) and for everyone else.
func _test_gun_muzzle() -> void:
	_check(FcClientFrame.muzzle_from_rig(true, false), "in first person your launch starts at the view model's muzzle")
	_check(not FcClientFrame.muzzle_from_rig(true, true), "in third person it starts at the held gun's muzzle, not the hidden view at the eye")
	_check(not FcClientFrame.muzzle_from_rig(false, false), "somebody else's starts at their held gun's muzzle")


## A grenade dropped onto the floor at [param at] from 2 m, with a fuse far longer than the test.
func _drop(game: FcGame, at: Vector3, sticks: bool) -> FcProjectiles.Flying:
	var spawn := GSWeaponSpawn.new()
	spawn.id = &"frag"
	spawn.origin = at + Vector3(0.0, 2.0, 0.0)
	spawn.velocity = Vector3(0.0, -6.0, 0.0)
	spawn.gravity_scale = 1.0
	spawn.radius = 0.1
	spawn.fuse_ticks = TICK_RATE * 60
	spawn.life_ticks = TICK_RATE * 70
	spawn.damage_type = game.combat.damage_type(&"blast")
	spawn.owner_entity = 0
	spawn.tick = game.current_tick()
	spawn.meta = {&"sticks": sticks}
	game.projectiles.launch(spawn)
	return game.projectiles.flying().back()


## Flies [param f] for [param ticks] and returns its highest upward speed after its first bounce.
func _fly(game: FcGame, f: Object, ticks: int) -> float:
	var up := -INF
	for _k in ticks:
		game.tick({})
		await get_tree().physics_frame
		if int(f.get(&"bounces")) >= 1:
			up = maxf(up, (f.get(&"velocity") as Vector3).y)
	return up


## Owner batch item 9: a frag comes back up off the floor, a sticky does not, and the cvars say how.
func _test_grenades(game: FcGame) -> void:
	_entered += 1
	print("grenades")
	var rules := game.grenades_rules
	_check(game.projectiles.grenade_rules == rules, "the projectile layer flies by the game's sv_grenade rules")
	_check(rules.max_bounces == 12 and is_equal_approx(rules.rest_speed, 1.2), "FC's defaults: 12 bounces, rest under 1.2 m/s", "%d %s" % [rules.max_bounces, rules.rest_speed])
	var here := Vector3(4.0, game.player_for(10).controller.state.position.y, 4.0)

	var frag := _drop(game, here, false)
	var up: float = await _fly(game, frag, TICK_RATE * 3)
	_check(up > 1.0, "a frag bounces back up off the floor", "%.2f m/s" % up)
	_check(frag.resting and frag.bounces >= 2, "and settles after a few hops", "%d bounces" % frag.bounces)

	var _set := rules.set_cvar("sv_grenade_bounce", "0")
	var dead := _drop(game, here, false)
	up = await _fly(game, dead, TICK_RATE)
	_check(dead.resting and dead.bounces == 1 and up <= 0.01, "sv_grenade_bounce 0 lands it dead", "%d bounces, %.2f" % [dead.bounces, up])
	_set = rules.set_cvar("sv_grenade_bounce", "0.45")

	_set = rules.set_cvar("sv_grenade_max_bounces", "1")
	var capped := _drop(game, here, false)
	up = await _fly(game, capped, TICK_RATE)
	_check(capped.resting and capped.bounces == 1, "sv_grenade_max_bounces 1 stops it on its first", str(capped.bounces))
	_set = rules.set_cvar("sv_grenade_max_bounces", "12")

	var sticky := _drop(game, here, true)
	up = await _fly(game, sticky, TICK_RATE)
	_check(sticky.resting and sticky.bounces == 0 and sticky.velocity == Vector3.ZERO, "a sticky sticks where it lands", str(sticky.bounces))
	_finished += 1


## Fires [param def]'s missile from 1.2 m over [param shooter]'s feet straight down, and flies it out.
func _fire_down(game: FcGame, shooter: int, def: GSWeaponDef) -> void:
	var b := def.tuning as GSWeaponBallistics
	var feet := game.player_for(shooter).controller.state.position
	var spawn := GSWeaponSpawn.new()
	spawn.id = def.id
	spawn.origin = feet + Vector3(0.6, 1.2, 0.0)
	spawn.velocity = Vector3(0.0, -30.0, 0.0)
	spawn.radius = 0.1
	spawn.life_ticks = TICK_RATE * 2
	spawn.damage_type = b.splash_type if b.splash_type != null else b.damage_type
	spawn.splash_radius = b.splash_radius
	spawn.splash_damage = b.splash_damage
	spawn.owner_entity = shooter
	spawn.tick = game.current_tick()
	game.projectiles.launch(spawn)


## A missile that leaves the muzzle slower than the shooter moves is still inside their body after the one-tick grace:
## it must stay in flight (self-burst while running or surfing), then fly on.
func _test_no_self_burst(game: FcGame, shooter: int) -> void:
	_entered += 1
	print("no self burst")
	game.combat.rules.self_damage = true
	game.end_spawn_protection(shooter)
	game.projectiles.clear()
	var def := _rocketjump_def()
	var b := def.tuning as GSWeaponBallistics
	var at := game.player_for(shooter).controller.state.position
	var hp := game.combat.health_of(shooter).health
	var spawn := GSWeaponSpawn.new()
	spawn.id = def.id
	spawn.origin = at + Vector3(0.0, 1.0, 0.0)
	spawn.velocity = Vector3(0.0, 0.0, 2.0)
	spawn.radius = 0.1
	spawn.life_ticks = TICK_RATE * 2
	spawn.damage_type = b.splash_type if b.splash_type != null else b.damage_type
	spawn.splash_radius = b.splash_radius
	spawn.splash_damage = b.splash_damage
	spawn.owner_entity = shooter
	spawn.tick = game.current_tick()
	game.projectiles.launch(spawn)
	for _k in 4:
		game.tick({})
		await get_tree().physics_frame
	_check(game.projectiles.live_count() == 1, "a missile still inside its shooter after the first tick is not detonated on them", str(game.projectiles.live_count()))
	_check(is_equal_approx(game.combat.health_of(shooter).health, hp), "and the shooter is unhurt", "%s -> %s" % [hp, game.combat.health_of(shooter).health])
	game.projectiles.clear()
	_finished += 1


## A vehicle's hull stops a missile on a map whose world is analytic boxes and holds no vehicles.
func _test_hull(game: FcGame) -> void:
	_entered += 1
	print("hull")
	if not ClassDB.class_has_method(&"GSSimFlights", &"set_bodies"):
		print("  skipped: the pinned gs-sim is older than API 198")
		_skipped += 1
		_finished += 1
		return
	game.projectiles.clear()
	var hull := RigidBody3D.new()
	hull.freeze = true
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 4.0, 4.0)
	shape.shape = box
	hull.add_child(shape)
	add_child(hull)
	hull.global_position = Vector3(0.0, 40.0, -20.0)
	for _k in 2:
		await get_tree().physics_frame
	var booms: Array[Vector3] = []
	var on_boom := func(at: Vector3, _spawn: GSWeaponSpawn) -> void: booms.append(at)
	var _c: int = game.projectiles.detonated.connect(on_boom)
	var spawn := GSWeaponSpawn.new()
	spawn.id = &"launcher"
	spawn.origin = Vector3(0.0, 40.0, 0.0)
	spawn.velocity = Vector3(0.0, 0.0, -60.0)
	spawn.radius = 0.1
	spawn.life_ticks = TICK_RATE * 2
	spawn.damage_type = game.combat.damage_type(&"blast")
	spawn.tick = game.current_tick()
	game.projectiles.launch(spawn)
	for _k in TICK_RATE:
		game.tick({})
		await get_tree().physics_frame
	game.projectiles.detonated.disconnect(on_boom)
	_check(booms.size() == 1 and absf(booms[0].z + 18.0) < 0.5, "a missile goes off on the hull, not past it", str(booms))
	hull.queue_free()
	_finished += 1


## How far [param id] rises over [param ticks] from where they stand now.
func _rise(game: FcGame, id: int, ticks: int) -> float:
	var start := game.player_for(id).controller.state.position.y
	var top := start
	for _k in ticks:
		game.tick({})
		await get_tree().physics_frame
		top = maxf(top, game.player_for(id).controller.state.position.y)
	return top - start


## One tick of [param id]'s commands with [param buttons] held on the weapon command.
func _press(game: FcGame, id: int, buttons: int) -> void:
	var w := GSWeaponCommand.new()
	w.buttons = buttons
	game.tick({id: [GSFpsCommand.new(), w]})
	await get_tree().physics_frame


## rm17/rm18 launcher D1 ("reload spends reserve but never loads"): the single launcher fired, reloaded and fired again through the
## player's own commands. The filmed HUD showed 1 | 11 for two cells and the capture drive then fired it; this keeps the game side honest.
func _test_launcher_reload(game: FcGame, id: int) -> void:
	_entered += 1
	print("launcher reload")
	var arsenal := game.player_for(id).arsenal
	var given := arsenal.give(&"launcher")
	var def: GSWeaponDef = arsenal.catalogue.get_def(&"launcher")
	var _held := arsenal.equip(def.slot)
	for _k in TICK_RATE:
		await _press(game, id, 0)
	var slot := arsenal.current()
	_check(given.ok and slot != null and slot.magazine == 1 and arsenal.ammo().count(def.ammo_type) == 12, "the launcher comes loaded 1 | 12", "%s | %s" % [slot.magazine if slot != null else -1, arsenal.ammo().count(def.ammo_type)])
	await _press(game, id, GSWeaponCommand.BUTTON_ATTACK)
	for _k in TICK_RATE:
		await _press(game, id, 0)
	_check(slot.magazine == 0, "one shot empties it", "%d | %d, reloading %s" % [slot.magazine, arsenal.ammo().count(def.ammo_type), arsenal.is_reloading()])
	await _press(game, id, GSWeaponCommand.BUTTON_RELOAD)
	var ticks := 0
	while ticks < TICK_RATE * 6 and (arsenal.is_reloading() or ticks == 0):
		await _press(game, id, 0)
		ticks += 1
	_check(not arsenal.is_reloading(), "the reload finishes", "%d ticks" % ticks)
	_check(slot.magazine == 1 and arsenal.ammo().count(def.ammo_type) == 11, "and loads the round it spent: 1 | 11", "%d | %d" % [slot.magazine, arsenal.ammo().count(def.ammo_type)])
	await _press(game, id, GSWeaponCommand.BUTTON_ATTACK)
	for _k in 4:
		await _press(game, id, 0)
	_check(slot.magazine == 0 and arsenal.ammo().count(def.ammo_type) == 11, "and the loaded round fires", "%d | %d" % [slot.magazine, arsenal.ammo().count(def.ammo_type)])
	_finished += 1


## Owner batch item 10: the Rocketjump throws its own shooter and spares them; a plain missile hurts and does not.
func _test_rocketjump(game: FcGame, shooter: int, other: int) -> void:
	_entered += 1
	print("rocketjump")
	game.combat.rules.self_damage = true
	# Spawn protection (3 s) would turn the plain missile's self damage away; firing ends it in play.
	game.end_spawn_protection(shooter)
	var p := game.player_for(shooter)
	p.controller.state.position = Vector3(0.0, p.controller.state.position.y, 0.0)
	game.player_for(other).controller.state.position = Vector3(30.0, p.controller.state.position.y, 30.0)
	for _k in 32:
		game.tick({})
		await get_tree().physics_frame

	var def := _rocketjump_def()
	var arsenal := p.arsenal
	var given := arsenal.give(&"launcher")
	_check(given.ok, "the shooter is handed the launcher", str(given.error))
	var _held := arsenal.equip(def.slot)
	var fitting := GSWeaponFitting.make(&"launcher")
	fitting.fit(&"warhead", FcRocketJump.ATTACHMENT)
	var fitted := arsenal.fit(def.slot, fitting)
	_check(fitted.ok and bool(arsenal.current_def().params.get(FcRocketJump.PARAM, false)), "and fits the Rocketjump warhead", str(fitted.error))

	var hp := game.combat.health_of(shooter).health
	_fire_down(game, shooter, arsenal.current_def())
	var rose: float = await _rise(game, shooter, TICK_RATE)
	# Standing on the floor the launch is cut by `jump_ground_scale` (0.6): about 6.8 m/s up against FC's gravity
	# of 22, a metre. A jump first takes the cut off; the plain missile below must stay under 0.3 m.
	_check(rose > 0.6, "its blast throws the shooter up", "%.2f m" % rose)
	_check(is_equal_approx(game.combat.health_of(shooter).health, hp), "without hurting them (sv_rocket_jump_self_damage_scale 0)", "%s -> %s" % [hp, game.combat.health_of(shooter).health])

	var off := GSWeaponFitting.make(&"launcher")
	var bare := arsenal.fit(def.slot, off)
	_check(bare.ok and not bool(arsenal.current_def().params.get(FcRocketJump.PARAM, false)), "the warhead comes off")
	for _k in TICK_RATE * 2:
		game.tick({})
		await get_tree().physics_frame
	hp = game.combat.health_of(shooter).health
	_fire_down(game, shooter, arsenal.current_def())
	rose = await _rise(game, shooter, TICK_RATE)
	_check(rose < 0.3, "a plain missile does not throw its shooter (sv_rocket_plain_jump_scale 0)", "%.2f m" % rose)
	_check(game.combat.health_of(shooter).health < hp, "and does hurt them", "%s -> %s, protected %s" % [hp, game.combat.health_of(shooter).health, game.combat.health_of(shooter).is_protected(game.current_tick())])

	var rules: RefCounted = game.rocket_rules
	var still := p.controller.state.velocity
	_check(not game.projectiles._world.throw_owner(p, def, rules, p.controller.state.position + Vector3(0.0, 0.0, 9.0)), "a blast out of reach pushes nobody")
	_check(p.controller.state.velocity == still, "and leaves their velocity alone")
	_finished += 1


func _labels(node: Node, out: PackedStringArray) -> PackedStringArray:
	if node is Label:
		out.append((node as Label).text)
	for child in node.get_children():
		_labels(child, out)
	return out


## Owner batch item 3 and the loadout: each launcher draws its own missile, and the menu names the mount.
## The effect scenes' particle cards that would draw a particle not born yet at full size.
func _unscaled_puffs() -> PackedStringArray:
	var out := PackedStringArray()
	for dir: String in ["res://scenes/fx", "res://addons/fc_weapons/fx"]:
		for file: String in ResourceLoader.list_directory(dir):
			if not file.ends_with(".tscn"):
				continue
			var root := (load(dir.path_join(file)) as PackedScene).instantiate()
			for node: Node in root.find_children("*", "CPUParticles3D", true, false):
				var mesh := (node as CPUParticles3D).mesh
				var mat := (node as CPUParticles3D).material_override as BaseMaterial3D
				if mat == null and mesh != null and mesh.get_surface_count() > 0:
					mat = mesh.surface_get_material(0) as BaseMaterial3D
				if mat != null and mat.billboard_mode == BaseMaterial3D.BILLBOARD_PARTICLES and not mat.billboard_keep_scale:
					out.append("%s/%s" % [file, node.name])
			root.free()
	return out


## The lights under [param view] that reach the first-person layer, or "none" with no light to look at.
## With no view, the lights of every effect scene.
func _lights_on_hands(view: Node) -> PackedStringArray:
	var root := view if view != null else _effect_scenes()
	var out := PackedStringArray()
	var lights := root.find_children("*", "Light3D", true, false)
	for light: Light3D in lights:
		if light.light_cull_mask & (1 << 19) != 0:
			out.append("%s/%s" % [light.get_parent().name, light.name])
	if lights.is_empty():
		out.append("none")
	if view == null:
		root.free()
	return out


## Every effect scene but the muzzle flash: that one is the player's own shot, and does light the hands that fired it.
func _effect_scenes() -> Node:
	var root := Node.new()
	for dir: String in ["res://scenes/fx", "res://addons/fc_weapons/fx"]:
		for file: String in ResourceLoader.list_directory(dir):
			if file.ends_with(".tscn") and file != "muzzle_flash.tscn":
				root.add_child((load(dir.path_join(file)) as PackedScene).instantiate())
	return root


## How far from a surface the explosion's smoke starts to thin, in metres; 0 with no fade.
func _smoke_fade() -> float:
	var root := (load("res://scenes/fx/explosion.tscn") as PackedScene).instantiate()
	var mesh := (root.get_node("Smoke") as CPUParticles3D).mesh
	var mat := mesh.surface_get_material(0) as BaseMaterial3D
	root.free()
	return mat.proximity_fade_distance if mat.proximity_fade_enabled else 0.0


## [param rocket] lands: its smoke stays in the world while a puff lives, and only then is the node taken back whole.
func _landed_trail(game: FcGame, view: FcProjectileView, rocket: Node3D) -> void:
	var trail := rocket.get_node(^"Trail") as CPUParticles3D
	game.projectiles.clear()
	view.present(0.1)
	_check(rocket.is_inside_tree() and trail.is_visible_in_tree() and not trail.emitting and not (rocket.get_node(^"Flame") as Node3D).visible,
		"a rocket that hit leaves its smoke in the air, without its flame")
	view.present(trail.lifetime)
	_check(not rocket.is_inside_tree() and (rocket.get_node(^"Flame") as Node3D).visible and view.drawn_count() == 0,
		"once the smoke is gone the rocket is kept for the next shot, whole")


func _test_view_and_menu(game: FcGame) -> void:
	_entered += 1
	print("view and menu")
	var view := FcProjectileView.new()
	add_child(view)
	view.projectiles = game.projectiles
	var drawn := {}

	for id: StringName in [&"launcher", &"quad_launcher", &"grenade_launcher", &"frag"]:
		var spawn := GSWeaponSpawn.new()
		spawn.id = id
		spawn.origin = Vector3(0.0, 30.0, 0.0)
		spawn.velocity = Vector3(10.0, 0.0, 0.0)
		spawn.fuse_ticks = TICK_RATE * 10 if id in [&"grenade_launcher", &"frag"] else 0
		spawn.tick = game.current_tick()
		game.projectiles.launch(spawn)
		view.present(1.0 / 60.0)
		drawn[id] = view.get_child(view.get_child_count() - 1)

	var on_hands := _lights_on_hands(view)
	_check(on_hands.is_empty(), "no round's light falls on the first-person hands it leaves", ", ".join(on_hands))
	for id: StringName in [&"launcher", &"quad_launcher"]:
		var node: Node = drawn[id]
		_check(node.get_node_or_null(^"Exhaust") != null and node.get_child_count() == 4, "the %s flies its own missile, with a motor glow" % id, str(node.get_children()))
		var trail := node.get_node_or_null(^"Trail") as CPUParticles3D
		_check(trail != null and not trail.local_coords and trail.lifetime >= 0.8 and trail.amount >= 24 and trail.position.z > 0.0,
			"the %s leaves a smoke trail behind it in world space (never a hair-thin dart)" % id, str(trail))
	_check((drawn[&"grenade_launcher"] as Node).get_node_or_null(^"Fuse") != null, "the grenade launcher's round is its own, fused")
	_check((drawn[&"frag"] as Node).get_node_or_null(^"Exhaust") == null, "a frag is still a grenade")
	var trail_node := drawn[&"launcher"].get_node(^"Trail") as CPUParticles3D
	drawn[&"launcher"].global_position -= Vector3(3.0, 0.0, 0.0)
	view.present(1.0 / 60.0)
	var back := trail_node.position.z - trail_node.emission_box_extents.z
	_check(trail_node.emission_box_extents.z >= 1.45 and back > 0.0 and back < 0.5,
		"a frame that moves a rocket 3 m smokes along all of it, not in one clump", "half length %.2f, starts %.2f behind" % [trail_node.emission_box_extents.z, back])
	var puff := (trail_node.mesh as QuadMesh).material as StandardMaterial3D
	_check(puff.albedo_texture != null and not puff.albedo_texture is GradientTexture2D and trail_node.angle_max - trail_node.angle_min > 90.0,
		"the smoke puff is a ragged texture spun to any angle, never a square or a smooth ball")
	_check(puff.billboard_keep_scale, "a puff keeps its scale, so one not born yet is not a black ball on the rocket")
	var washed := _lights_on_hands(null)
	_check(washed.is_empty(), "no blast's or fire's light falls on the first-person hands", ", ".join(washed))
	var loose := _unscaled_puffs()
	_check(loose.is_empty(), "every particle card in the effect scenes keeps its scale too", ", ".join(loose))
	var fade := _smoke_fade()
	_check(fade >= 2.0, "an explosion's smoke thins out over %.1f m before a floor or wall, not in a hard line" % fade)
	var ramp := (drawn[&"launcher"].get_node(^"Trail") as CPUParticles3D).color_ramp
	_check(ramp.get_color(0).a == 0.0, "a puff is clear at birth, so none sits in the shooter's face at the muzzle")
	var flame := drawn[&"launcher"].get_node_or_null(^"Flame") as MeshInstance3D
	_check(flame != null and flame.position.z > 0.2 and flame.position.z < 0.35 and ((flame.mesh as QuadMesh).material as StandardMaterial3D).albedo_texture != null,
		"a rocket has a soft flame at its tail, so from behind it is not a flat black or orange disc", str(flame))
	_check(flame != null and (flame.mesh as QuadMesh).size.x <= 0.12, "the flame is about the rocket's own width, so its shape shows from behind", str(flame))
	_check((drawn[&"grenade_launcher"] as Node).get_node_or_null(^"Trail") == null, "a fused round leaves no rocket smoke")
	var shell: Node3D = view.call(&"_make", &"grenade_launcher", false)
	_check(shell.get_node_or_null(^"Flame") == null and shell.get_node_or_null(^"Trail") == null and shell.get_node_or_null(^"Fuse") != null,
		"the grenade launcher's own round has no rocket motor, only its fuse light", str(shell.get_children()))
	shell.free()
	_landed_trail(game, view, drawn[&"launcher"])
	view.queue_free()
	_test_muzzle_start(game)

	var base := FcPlayer.weapon_catalogue().get_def(&"launcher")
	var choices := FcAttach.catalogue().choices_for(base)
	_check(FcRocketJump.ATTACHMENT in choices.get(&"warhead", []), "the launcher takes the Rocketjump on its warhead mount", str(choices.keys()))
	var menu := GSWeaponAttachMenu.new()
	add_child(menu)
	menu.open(FcAttach.catalogue(), base, GSWeaponFitting.make(&"launcher"))
	var heads := Array(_labels(menu, PackedStringArray())).filter(func(t: String) -> bool: return t.ends_with("Warhead"))
	_check(heads.size() == 1, "the loadout menu has a Warhead row", str(_labels(menu, PackedStringArray())))
	menu.queue_free()
	_finished += 1
