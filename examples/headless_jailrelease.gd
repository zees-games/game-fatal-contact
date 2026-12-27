extends Node

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcBots := preload("../game/fc_bots.gd")

## A surf map's jail through the global importer: a pad beside the jail keeps its authored target, the cell's glass is one-way, and the use key on the button swings the jail doors.
##
## [codeblock]
## godot --headless --path . res://examples/headless_jailrelease.tscn
## [/codeblock]

const TICK_RATE := 64
const EXPECTED_CHECKS := 35
const MAP := &"surf_10x_reloaded_fixed"
const BUTTON := 271
const DOOR := 308

var _checks := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _volume(manifest: Dictionary, entity: int) -> Dictionary:
	for v: Variant in manifest["volumes"]:
		if int((v as Dictionary).get("entity", -1)) == entity:
			return v
	return {}


func _at(manifest: Dictionary, name: String) -> Vector3:
	var a: Array = manifest["destinations"][name]["at"]
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _door_pose(world: GSMapWorld) -> Transform3D:
	var e: GSMapEntity = world.io.entity_of(DOOR)
	return e.node.global_transform if e.node != null else Transform3D.IDENTITY


func _run() -> void:
	var map: FcMap = FcMap.imported(MAP)
	if map == null:
		print("  skip  %s is not linked (fc-surf-dm-maps)" % MAP)
		get_tree().quit(0)
		return
	var prefix := FcBspMap.world_prefix(String(MAP), map.manifest_path.get_base_dir())
	var got: GSResult = GSMapBspMesh.load_prefix(prefix)
	_check(got.ok, "the converted world reads", str(got.error))
	if not got.ok:
		get_tree().quit(1)
		return
	var manifest: Dictionary = (got.value as GSMapBspMesh).manifest

	var cell := GSMapOneWayGlass.cell_of(manifest)
	_check(not cell.is_empty(), "the jail cell is found by shape")
	var centre: Vector3 = cell.get("centre", Vector3.ZERO)
	_check(centre.distance_to(_at(manifest, "jail1")) < 3.0, "and it is where the falls land", str(centre))

	var pad := _volume(manifest, 60)
	# The converter reads the map as authored (release_pits is opt-in since its fidelity audit): the pad keeps the
	# author wiring to the doorstep, and the record carries no retarget.
	_check(not pad.has("retargeted_from"), "the pad by the ice post is not re-aimed by the converter")
	_check(str(pad.get("target", "")) == "outside_jail", "and keeps the target its author wrote", str(pad.get("target", "")))
	var exit := _volume(manifest, 94)
	_check(str(exit.get("target", "")) == "jailbreak" and not exit.has("retargeted_from"), "while the jail's own exit still opens onto its doorstep")
	var falls := 0
	for v: Variant in manifest["volumes"]:
		falls += 1 if str((v as Dictionary).get("target", "")) == "jail1" else 0
	_check(falls >= 3, "and the falls still land in the cell", str(falls))

	var hook := GSMapOneWayGlass.hook(centre, float(cell["radius"]))
	var made: Variant = hook.call({"glass": "glass", "tint": []})
	_check(made is ShaderMaterial, "clear glass takes the one-way material")
	_check(hook.call({"glass": "bars", "tint": []}) == null, "while bars keep their own look")
	_check(GSMapOneWayGlass.sees_solid(centre, centre, float(cell["radius"])) and not GSMapOneWayGlass.sees_solid(centre + Vector3(0, 0, 30), centre, float(cell["radius"])), "the glass is solid from inside the cell and clear from outside")

	var game := FcGame.new()
	game.name = "G"
	game.tick_rate = TICK_RATE
	game.headless = true
	game.register_service = false
	game.mode = FcMode.team_deathmatch()
	add_child(game)
	var ready := game.setup(map)
	_check(ready.ok, "a game sets up on the map", str(ready.error))
	game.start(0)
	var _a := game.add_player(21, "A")
	game.tick({})
	var mio = game.map_io
	if mio == null:
		_check(false, "the map builds a mover world")
		get_tree().quit(1)
		return
	var world: GSMapWorld = mio.world
	var before := _door_pose(world)
	var button: GSMapEntity = world.io.entity_of(BUTTON)
	var player := game.player_for(21)
	var eye: Vector3 = button.origin(world.io) + Vector3(0.0, 1.0, 0.0)
	player.controller.state.position = eye - Vector3(0.0, 1.6, 0.0)
	var pressed: bool = mio.press_for(_AimAt.new(eye, button.origin(world.io) - eye), 21)
	for _k in TICK_RATE * 2:
		game.tick({})
		await get_tree().physics_frame
	var after := _door_pose(world)
	_check(pressed, "the use key presses the jail button")
	_check(not after.is_equal_approx(before), "and the jail door swings")

	_check_glass_sight(game, centre)
	await _check_body_teams(game, map)

	var ok := _failed == 0 and _checks == EXPECTED_CHECKS
	print("%d checks, %d failed (expected %d)" % [_checks, _failed, EXPECTED_CHECKS])
	get_tree().quit(0 if ok else 1)


## The jail glass as a rule for gameplay: a bot inside cannot see out, a shot from inside stops at the glass, a shooter
## outside reaches in, and a camera (plain world-layer ray) is unaffected.
func _check_glass_sight(game: FcGame, centre: Vector3) -> void:
	var rules: GSMapGlassSight = game.glass_rules
	_check(rules.glass_mask != 0 and rules.centre.distance_to(centre) < 0.01, "the game's glass rule has the cell and the glass layer", str(rules.glass_mask))
	_check(rules.problem() == "" and rules.world_mask != 0 and rules.glass_mask & rules.world_mask == 0, "the glass has its own bit, apart from the world's", rules.problem())
	var root := game.map.collision_root
	var space := root.get_world_3d().direct_space_state
	var glass_body: StaticBody3D = null
	for child in root.find_children("*", "StaticBody3D", true, false):
		if (child as StaticBody3D).collision_layer & rules.glass_mask != 0:
			glass_body = child
	_check(glass_body != null and (glass_body.collision_layer & rules.glass_mask) == rules.glass_mask, "the glass hulls sit on their own layer")
	# The nearest window: a glass hit with open world-layer air 1.5 m inside and 5 m outside. The rule's cell is moved there
	# for the checks (the map's own cell centre is not beside a window), and restored after.
	var dir := Vector3.ZERO
	var edge := Vector3.ZERO
	var best := INF
	var tried := 0
	for body in root.find_children("*", "StaticBody3D", true, false):
		if (body as StaticBody3D).collision_layer & rules.glass_mask == 0:
			continue
		for shape_node in body.get_children():
			var sh := (shape_node as CollisionShape3D).shape as ConvexPolygonShape3D
			if sh == null:
				continue
			var c := Vector3.ZERO
			for pt in sh.points:
				c += pt
			c = (shape_node as Node3D).global_transform * (c / float(sh.points.size()))
			for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
				for sign in [-1.0, 1.0]:
					var d: Vector3 = axis * sign
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(c - d * 4.0, c, rules.glass_mask))
					if hit.is_empty():
						continue
					tried += 1
					var h: Vector3 = hit["position"]
					if h.distance_to(centre) >= best:
						continue
					if space.intersect_ray(PhysicsRayQueryParameters3D.create(h - d * 1.5, h - d * 0.01, 1)).is_empty() \
							and space.intersect_ray(PhysicsRayQueryParameters3D.create(h + d * 0.01, h + d * 3.5, 1)).is_empty():
						best = h.distance_to(centre)
						dir = d
						edge = h
	_check(dir != Vector3.ZERO, "a window of the glass layer with open air on both sides", "%s at %.1f, %d faces tried" % [edge, best, tried])
	if dir == Vector3.ZERO:
		return
	var origin := edge - dir * 1.5
	var real_centre := rules.centre
	rules.centre = origin
	var beyond := edge + dir * 3.0
	var far := origin + dir * (rules.radius + 4.0)
	var trace: GSTrace = game.combat.trace
	var bots := FcBots.world_for(game)
	_check(not bots.line_of_sight(origin, beyond), "a bot inside cannot see out through the glass")
	rules.block_sight = false
	var open := bots.line_of_sight(origin, beyond)
	rules.block_sight = true
	_check(open, "sv_glass_block_sight 0 lets it see out", "origin %s edge %s beyond %s" % [origin, edge, beyond])
	_check(not rules.blocks(space, far, edge - dir * 0.5), "a query from outside the cell is never stopped by the glass layer")
	var out_hit := trace.ray(origin, dir, 40.0)
	_check(out_hit.blocked and out_hit.distance < origin.distance_to(edge) + 0.1, "a shot from inside stops at the glass", "%.2f of %.2f" % [out_hit.distance, origin.distance_to(edge)])
	rules.block_shots = false
	var through := trace.ray(origin, dir, 40.0)
	rules.block_shots = true
	_check(not through.blocked or through.distance > origin.distance_to(edge) + 0.1, "sv_glass_block_shots 0 lets it out", "%s %.2f vs %.2f edge, mask %d" % [through.blocked, through.distance, origin.distance_to(edge), trace.collision_mask])
	var shot_in := trace.ray(far, -dir, 40.0)
	_check(not (shot_in.blocked and absf(shot_in.distance - far.distance_to(edge)) < 0.1), "a shooter outside reaches in past the glass")
	var cam := PhysicsRayQueryParameters3D.create(origin, beyond, 1)
	_check(space.intersect_ray(cam).is_empty() or (space.intersect_ray(cam)["position"] as Vector3).distance_to(edge) > 0.1, "a camera ray (world layer) is not stopped by the glass")
	rules.centre = real_centre


## Stands in for a player looking along a direction.
class _AimAt:
	var at: Vector3
	var dir: Vector3

	func _init(pos: Vector3, look: Vector3) -> void:
		at = pos
		dir = look.normalized()

	func muzzle_position() -> Vector3:
		return at

	func aim_direction() -> Vector3:
		return dir


## The bodies the map's logic is handed carry the team number a map's `filter_activator_tfteam`/`_team` filters speak (Source's 2 red,
## 3 blue, from the side's spawn tag), and none in a free-for-all, where a team filter has nobody to ask (trigger_hurt anti-camp barriers).
func _check_body_teams(game: FcGame, map: FcMap) -> void:
	var _b := game.add_player(22, "B")
	game.tick({})
	var teams := {}
	var team_bodies: Array = game.map_io.bodies()
	for body: Dictionary in team_bodies:
		teams[int(body["id"])] = int(body.get("team", 0))
	_check(teams.size() == 2, "both players are bodies", str(teams))
	var seen := teams.values()
	_check(seen.all(func(t: int) -> bool: return t == 2 or t == 3), "in a team mode each body carries Source team 2 or 3", str(teams))
	_check(game.map_io.source_team_of(0) == 0 and game.map_io.source_team_of(99) == 0, "no side, no number")
	_check_dod_numbers(game)

	var ffa := FcGame.new()
	ffa.name = "FFA"
	ffa.tick_rate = TICK_RATE
	ffa.headless = true
	ffa.register_service = false
	ffa.mode = FcMode.free_for_all()
	add_child(ffa)
	var ready := ffa.setup(map)
	var _s := ready.ok
	ffa.start(0)
	var _c := ffa.add_player(31, "C")
	ffa.tick({})
	var bodies: Array = ffa.map_io.bodies() if ffa.map_io != null else []
	_check(bodies.size() == 1, "a free-for-all has its body", str(bodies.size()))
	_check(not (bodies[0] as Dictionary).has("team") if not bodies.is_empty() else false, "and it carries no team")
	_check_team_filtered_hurt(team_bodies, bodies)


## A Day of Defeat map numbers its sides the other way round (2 Allies, which spawn as blue; 3 Axis, red), so its spawn protection hurts the enemy.
func _check_dod_numbers(game: FcGame) -> void:
	var sides: Array = game.teams().map(func(side: GSTeam) -> int: return side.id)
	var numbers := func() -> Array: return sides.map(func(id: int) -> int: return game.map_io.source_team_of(id))
	var usual: Array = numbers.call()
	var no_outputs: Array = []
	var dod := GSMapIO.new()
	dod.load_records([{"index": 0, "classname": "dod_control_point", "targetname": "", "parentname": "", "pairs": [], "outputs": no_outputs}])
	game.map_io.read_numbering(dod)
	var swapped: Array = numbers.call()
	_check(usual.has(2) and usual.has(3) and swapped == usual.map(func(n: int) -> int: return 5 - n if n != 0 else 0),
			"a Day of Defeat map swaps the two numbers", "%s -> %s" % [usual, swapped])
	game.map_io.read_numbering(game.map_io.world.io)
	_check(numbers.call() == usual, "and any other map keeps them")
	# The manifest's copies of a base's own field have no team, so they would kill the side the field guards.
	var mechanics := FcMap.FcMapMechanics.new()
	mechanics.hurt = [{"box": AABB(Vector3.ONE, Vector3.ONE), "damage": 1000.0}, {"box": AABB(Vector3.ONE * 9.0, Vector3.ONE), "damage": 1000.0},
		{"box": AABB(Vector3.ONE, Vector3.ONE), "damage": 1000.0, "team": 1}]
	var gone := mechanics.drop_hurts_inside([AABB(Vector3.ZERO, Vector3.ONE * 4.0)])
	_check(gone == 1 and mechanics.hurt.size() == 2, "a hurt the live map runs behind a team filter leaves the manifest's list", "%d gone" % gone)


## What the map does with those bodies: a hurt volume behind a `filter_activator_tfteam` for red (the anti-spawn-camp trigger of cp-orange-final, which stands
## on blue's end) hurts only a body carrying team 2 and never a team-mate of the end it guards, nor a free-for-all body, while an unfiltered volume hurts all.
func _check_team_filtered_hurt(team_bodies: Array, ffa_bodies: Array) -> void:
	var io := GSMapIO.new()
	io.rate = 60
	var no_outputs: Array = []
	var records: Array = []
	for r: Array in [[0, "trigger_hurt", "h_red", [["damage", "20"], ["damagetype", "1"]]], [1, "trigger_hurt", "h_all", [["damage", "20"], ["damagetype", "1"]]],
			[2, "filter_activator_tfteam", "f_red", [["teamnum", "2"], ["negated", "Allow entities that match criteria"]]]]:
		records.append({"index": r[0], "classname": r[1], "targetname": r[2], "parentname": "", "pairs": r[3], "outputs": no_outputs})
	io.load_records(records)
	var lo := Vector3(-10, -1, -10)
	var hi := Vector3(10, 5, 10)
	var planes: Array = [[1, 0, 0, hi.x], [-1, 0, 0, -lo.x], [0, 1, 0, hi.y], [0, -1, 0, -lo.y], [0, 0, 1, hi.z], [0, 0, -1, -lo.z]]
	var vols: Array = []
	for i in 2:
		vols.append({"entity": i, "model": 1, "classname": "trigger_hurt", "kind": "hurt", "targetname": "h_red" if i == 0 else "h_all",
				"spawnflags": 1, "disabled": false, "outputs": [], "brushes": [planes]})
	vols[0]["filter"] = "f_red"
	var volumes := GSMapVolumes.build(GSMapEntities.from_manifest({"volumes": vols}), io)
	var hurt := {}
	io.damage_fn = func(body: Variant, _amount: float, _kind: String, attacker: Variant) -> void:
		hurt["%s:%s" % [(attacker as GSMapEntity).targetname, body]] = true
	var all: Array = []
	for body: Dictionary in team_bodies + ffa_bodies:
		var at := body.duplicate()
		at["position"] = Vector3.ZERO
		all.append(at)
	for i in 5:
		io.advance(1)
		volumes.step(all)
	var team_ok := true
	for body: Dictionary in team_bodies:
		team_ok = team_ok and (hurt.has("h_red:%s" % body["body"]) == (int(body.get("team", 0)) == 2))
	_check(team_ok, "a red-filtered hurt volume hurts only the body carrying team 2, not the side whose spawn it guards", str(hurt))
	_check(not hurt.has("h_red:%s" % ffa_bodies[0]["body"]), "and never a free-for-all body, which has no team")
	_check(hurt.has("h_all:%s" % ffa_bodies[0]["body"]), "an unfiltered volume still hurts that body")
