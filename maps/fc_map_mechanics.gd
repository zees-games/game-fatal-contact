extends RefCounted

const FcBspMap := preload("fc_bsp_map.gd")
const FcBoxGrid := preload("fc_box_grid.gd")
const FcMapLayer := preload("../game/fc_map_layer.gd")

## What an imported combat surf map's brush entities DO to a player: its pushes, gravity
## volumes, conveyors, water, ladders and hurt volumes.
##
## [b]A copy of game-airdrift's `AirdriftMapMechanics`, not a dependency.[/b] A game cannot name
## another game's script and a delivered pack cannot resolve a `class_name`, so this is the
## half Fatal Contact needs, preloaded by path, in metres (the manifest's units through
## [constant FcBspMap.METRES_PER_UNIT], as the rest of the loader converts). The
## importer's `tools/bsp_mechanics.py` in Airdrift writes the manifest's `mechanics` block;
## this reads it.
##
## Every volume is an [AABB] in metres and every question a box test against the player's
## own hull, for the reason [GSFpsSwimMode] gives: an [Area3D] answers after the physics
## step on the main loop, and a client replaying ten ticks of prediction cannot ask one
## where it WAS. A box list gives the server and the client's replay the same answer.
##
## What it runs, and where it differs from Airdrift on purpose:
##
## - [b]A push[/b] (`trigger_push`) is the engine's base velocity: while the hull is inside,
##   the player is displaced by the push on top of their own velocity, which gravity and
##   friction never touch; on leaving, the push is added to the velocity, so a booster
##   sends you on at its speed. A "once" push is added on entering. An upward push lifts a
##   player off the ground.
##   [b]Stateless, where Airdrift keeps a per-tick history.[/b] Airdrift remembers which
##   pushes held a player in a dictionary keyed by `GSFpsState.tick`, and that counter
##   does not travel: after a rewind the client's copy keeps counting from its newest tick
##   while the position is the server's, so a history keyed by it reads the wrong tick on
##   every replay. Here "was this player in it" is asked of the hull where the tick
##   STARTED (the state a replay starts from, so both ends ask the same question), and a
##   push whose own displacement carries the player out of its box hands its velocity
##   over on that same tick, because the next tick starts outside and could not know. A
##   teleport forgets a push by itself, too: the next tick starts at the destination.
## - [b]Gravity[/b] (`trigger_gravity`) scales the fall while airborne inside.
## - [b]A conveyor[/b] (`func_conveyor`) carries a player standing on its top.
## - [b]Water[/b] and [b]ladders[/b] are lists handed to the player's [GSFpsSwimMode] and
##   ladder mode (`fc_ladder_mode.gd`).
## - [b]Hurt[/b] (`trigger_hurt`) is REAL damage here, where Airdrift treats 100 or more as a
##   death and ignores the rest because a timer run has no health. The engine these maps
##   come from reads `damage` as per second and deals it in half-second pulses; Fatal Contact does
##   the same through gs-combat as world damage, on the server, so the kill feed, the
##   scoreboard and the statistics hear it like any other death. A negative amount heals,
##   as it does there. See `FcGame._hurt_from_map`. Not predicted: health is the
##   server's and replicates.
## - [b]Sinking blocks[/b] (`blocks`) are not ported. None of the ten combat surf maps has
##   one, and the mechanic is a timer-map's: a per-player delay that ends in a teleport the
##   GAME performs, plus the plate it sends you to — a second event path into the match
##   for a map that does not exist. [method read] counts them so a map that gains one says
##   so in [method describe_lines] instead of silently standing still.

## How far a foot may be off a conveyor's top and still be standing on it, metres.
const STAND_TOLERANCE := 3.0 * FcBspMap.METRES_PER_UNIT

## How far below the feet a volume still touches the player, metres.
const TOUCH_BELOW := 2.0 * FcBspMap.METRES_PER_UNIT

## The interval a hurt volume deals its damage at, seconds: the engine's own half second.
const HURT_INTERVAL := 0.5

## Solid brush classes an older converter wrote as water because of their paint. surf_legends' first ramps are a
## `func_breakable` in a water material: their 127 x 83 x 44 m bounding box had a surfer swimming through the air.
const SOLID_PAINTED: Array[String] = ["func_breakable", "func_button", "func_rot_button", "func_door", "func_door_rotating", "func_rotating"]

## Seconds between a locker's resupplies of one player.
const REGEN_INTERVAL := 1.0

var water: Array[AABB] = []
var ladders: Array[AABB] = []
var pushes: Array[Dictionary] = []      # {box: AABB, push: Vector3 m/s, once: bool}
var gravity: Array[Dictionary] = []     # {box: AABB, scale: float}
var hurt: Array[Dictionary] = []        # {box: AABB, damage: float per second, team: int}: team 0 = hurts everybody, 1 red, 2 blue
var conveyors: Array[Dictionary] = []   # {box: AABB, push: Vector3 m/s}
var regen: Array[Dictionary] = []       # {box: AABB, team: int}: resupply lockers, team 0 = either side

## Broadphase grids over the lists above, built on first use and again when a list changes size
## (a test or [method drop_hurts_holding] edits them). One player tests only the few boxes near it.
var _grid_push: FcBoxGrid = null
var _grid_gravity: FcBoxGrid = null
var _grid_conveyor: FcBoxGrid = null
var _grid_hurt: FcBoxGrid = null
var _grid_water: FcBoxGrid = null
var _near := PackedInt32Array()

## Sinking blocks the manifest lists, which this does not run. See the class note.
var blocks_skipped: int = 0


## Reads the manifest's `mechanics` block. A manifest written before there was one reads
## as nothing, which is what such a map has always had.
func read(manifest: Dictionary) -> void:
	var block: Dictionary = manifest.get("mechanics", {})

	for v: Variant in block.get("water", []):
		var d: Dictionary = v
		if not SOLID_PAINTED.has(str(d.get("from", ""))):
			water.append(_box(d))
	for v: Variant in block.get("ladders", []):
		ladders.append(_box(v))
	for v: Variant in block.get("push", []):
		var d: Dictionary = v
		pushes.append({"box": _box(d), "push": FcBspMap.to_metres(d.get("push")),
			"once": bool(d.get("once", false))})
	for v: Variant in block.get("gravity", []):
		var d: Dictionary = v
		gravity.append({"box": _box(d), "scale": float(d.get("scale", 1.0))})
	for v: Variant in block.get("hurt", []):
		var d: Dictionary = v
		hurt.append({"box": _box(d), "damage": float(d.get("damage", 0.0)), "team": 0})
	# A team-filtered `trigger_hurt` (`filter_activator_tfteam`): `team` names the side it hurts, and only that side feels it.
	for v: Variant in block.get("hurt_team", []):
		var d: Dictionary = v
		var side := 0
		match str(d.get("team", "")):
			"red":
				side = 1
			"blue":
				side = 2
		hurt.append({"box": _box(d), "damage": float(d.get("damage", 0.0)), "team": side})
	for v: Variant in block.get("conveyors", []):
		var d: Dictionary = v
		conveyors.append({"box": _box(d), "push": FcBspMap.to_metres(d.get("push"))})

	blocks_skipped = (block.get("blocks", []) as Array).size()


func is_empty() -> bool:
	return water.is_empty() and ladders.is_empty() and pushes.is_empty() \
		and gravity.is_empty() and hurt.is_empty() and conveyors.is_empty() and regen.is_empty()


## Reads the resupply lockers (`func_regenerate`, recorded as `regenerate` volumes) from the converted world's manifest at [param prefix] (no
## extension), which carries the gs-map `volumes` the legacy manifest does not. TF's TeamNum 2 is red and 3 blue here (1 and 2); 0 serves both. No
## world beside the map reads as no lockers.
func read_world(prefix: String, map_id: String = "") -> void:
	if prefix.is_empty():
		return
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(prefix + ".json"))
	if not doc is Dictionary:
		return
	if not map_id.is_empty():
		doc = FcMapLayer.patched(doc, map_id)
	for v: Variant in (doc as Dictionary).get("volumes", []):
		var rec: Dictionary = v
		if str(rec.get("kind", "")) != "regenerate":
			continue
		var team := maxi(0, int(rec.get("team", 0)) - 1)
		regen.append({"box": GSMapVolume.from_record(rec).bounds(), "team": team})


## Whether a player of [param team] standing at [param feet] is in a locker that serves that side.
func regen_at(feet: Vector3, tunables: GSFpsTunables, crouch_fraction: float, team: int) -> bool:
	if regen.is_empty():
		return false
	var hull := hull_at(feet, tunables, crouch_fraction)
	for r: Dictionary in regen:
		var side: int = r["team"]
		if (side == 0 or side == team) and (r["box"] as AABB).intersects(hull):
			return true
	return false


## Whether [method simulate] can change a state: the map has pushes, gravity or conveyors.
func acts() -> bool:
	return not (pushes.is_empty() and gravity.is_empty() and conveyors.is_empty())


## The volume a player's hull is tested against: the standing (or crouched) hull, and two
## units under the feet as well. A trigger lying ON the floor (surf_fruits' pushes are
## 1-unit sheets) is touched by a player standing on it, and the hull alone only grazes it.
static func hull_at(feet: Vector3, tunables: GSFpsTunables, crouch_fraction: float) -> AABB:
	var r := tunables.radius
	var height := tunables.height_at(crouch_fraction)
	return AABB(feet - Vector3(r, TOUCH_BELOW, r), Vector3(r * 2.0, height + TOUCH_BELOW, r * 2.0))


## One tick of the pushes, gravity and conveyors on [param state], after the motor has
## moved it. [param start] is where the player stood when the tick began.
func simulate(motor: GSFpsMotor, state: GSFpsState, start: Vector3, delta: float) -> void:
	if motor == null or state.mode == GSFpsState.Mode.NOCLIP:
		return

	var tunables := motor.tunables
	var hull := hull_at(state.position, tunables, state.crouch_fraction)

	_pushes(motor, state, hull, hull_at(start, tunables, state.crouch_fraction), delta)

	if not state.is_grounded():
		if gravity.is_empty():
			return
		_grid_gravity = _fresh(_grid_gravity, gravity)
		_grid_gravity.query(hull, _near)
		for i in _near:
			var g: Dictionary = gravity[i]
			if (g["box"] as AABB).intersects(hull):
				state.velocity.y += (1.0 - float(g["scale"])) * tunables.gravity * delta
				break
	else:
		if conveyors.is_empty():
			return
		_grid_conveyor = _fresh(_grid_conveyor, conveyors)
		var reach := tunables.radius
		var feet := state.position
		_grid_conveyor.query(AABB(feet - Vector3(reach, 0.0, reach), Vector3(reach * 2.0, 0.0, reach * 2.0)), _near)
		for i in _near:
			var c: Dictionary = conveyors[i]
			if _standing_on(c["box"], state.position, tunables.radius):
				_displace(motor, state, c["push"], delta)
				break


## The indexes into [member hurt] of every volume the hull touches, so a caller can time each one on its own: the engine these maps come from times a
## hurt trigger per trigger, and a player stepping from one into the next takes the second's pulse at once. A team-filtered volume is skipped for the
## other side; [param team] 0 (no side) is hurt by the untagged ones only.
func hurts_at(feet: Vector3, tunables: GSFpsTunables, crouch_fraction: float, team: int = 0) -> PackedInt32Array:
	var touched := PackedInt32Array()
	if hurt.is_empty():
		return touched

	var hull := hull_at(feet, tunables, crouch_fraction)
	_grid_hurt = _fresh(_grid_hurt, hurt)
	_grid_hurt.query(hull, _near)
	for i in _near:
		var side := int(hurt[i].get("team", 0))
		if side != 0 and side != team:
			continue
		if (hurt[i]["box"] as AABB).intersects(hull):
			touched.append(i)

	return touched


## Removes every untagged damaging hurt volume that a spawn stands in, and returns how many went. Those are team spawn-room fields
## (`filter_activator_tfteam`: they kill the ENEMY team only) from a manifest older than the importer's `hurt_team`, so with every side spawning in
## them they killed whoever spawned: 34 of cp-orange-final's 81 spawns sat in one, and "the world" took most of its kills.
func drop_hurts_holding(points: Array[Vector3], tunables: GSFpsTunables) -> int:
	var kept: Array[Dictionary] = []
	for v: Dictionary in hurt:
		var holds := false
		if float(v["damage"]) > 0.0 and int(v.get("team", 0)) == 0:
			for p in points:
				if (v["box"] as AABB).intersects(hull_at(p, tunables, 0.0)):
					holds = true
					break
		if not holds:
			kept.append(v)

	var gone := hurt.size() - kept.size()
	hurt = kept
	_grid_hurt = null
	return gone


func _pushes(motor: GSFpsMotor, state: GSFpsState, hull: AABB, before: AABB, delta: float) -> void:
	if pushes.is_empty():
		return

	var base := Vector3.ZERO
	var was := Vector3.ZERO

	_grid_push = _fresh(_grid_push, pushes)
	_grid_push.query(hull.merge(before), _near)
	for pi in _near:
		var p: Dictionary = pushes[pi]
		var box: AABB = p["box"]
		var push: Vector3 = p["push"]
		var inside := box.intersects(hull)
		var was_inside := box.intersects(before)

		if p["once"]:
			# Added on entering, once: in it now and not where the tick began.
			if inside and not was_inside:
				state.velocity += push
				if push.y > 0.0 and state.is_grounded():
					motor.set_mode(state, GSFpsState.Mode.AIR)
			continue

		if inside:
			base += push
		if was_inside:
			was += push

	if base != Vector3.ZERO:
		if base.y > 0.0 and state.is_grounded():
			motor.set_mode(state, GSFpsState.Mode.AIR)
		_displace(motor, state, base, delta)

		# Carried out of it by its own push: the base velocity is the player's from here,
		# on this tick, because the next one starts outside and would never know. This is
		# how nearly every booster is left — a floor sheet pushes you off its own end.
		var after := hull_at(state.position, motor.tunables, state.crouch_fraction)
		var still := false
		_grid_push.query(after, _near)
		for pi in _near:
			var p: Dictionary = pushes[pi]
			if not p["once"] and (p["box"] as AABB).intersects(after):
				still = true
				break
		if not still:
			state.velocity += base
	elif was != Vector3.ZERO:
		# Out of it this tick: the base velocity becomes the player's own, which is what
		# makes a booster a booster rather than a moving walkway.
		state.velocity += was


## Moves [param state] by [param velocity] for one tick through the motor's own sweep,
## leaving the player's own velocity as it was: a base velocity is not the player's.
static func _displace(motor: GSFpsMotor, state: GSFpsState, velocity: Vector3, delta: float) -> void:
	var own := state.velocity
	state.velocity = velocity
	motor.move_and_slide(state, delta)
	state.velocity = own


static func _standing_on(box: AABB, feet: Vector3, reach: float) -> bool:
	if absf(feet.y - box.end.y) > STAND_TOLERANCE:
		return false
	return feet.x > box.position.x - reach and feet.x < box.end.x + reach \
		and feet.z > box.position.z - reach and feet.z < box.end.z + reach


static func _boxes_of(rows: Array[Dictionary]) -> Array[AABB]:
	var out: Array[AABB] = []
	for r: Dictionary in rows:
		out.append(r["box"])
	return out


## The grid of [param rows] in [param grid], rebuilt when it is missing or the list changed size.
static func _fresh(grid: FcBoxGrid, rows: Array[Dictionary]) -> FcBoxGrid:
	if grid != null and grid.size() == rows.size():
		return grid
	var g := FcBoxGrid.new()
	g.build(_boxes_of(rows))
	return g


## Whether any water box holds [param point] (a waist). [GSFpsSwimMode.update] does nothing for a
## player the water does not hold, so a caller may skip it for those.
func water_holds(point: Vector3) -> bool:
	if water.is_empty():
		return false
	if _grid_water == null or _grid_water.size() != water.size():
		_grid_water = FcBoxGrid.new()
		_grid_water.build(water)
	var near := PackedInt32Array()
	_grid_water.query(AABB(point, Vector3.ZERO), near)
	for i in near:
		if water[i].has_point(point):
			return true
	return false


## A manifest box in metres. `abs()` for [method FcBspMap.bounds_of]'s reason: the
## importer's corners are not min and max on every axis.
static func _box(v: Variant) -> AABB:
	var d: Dictionary = v
	var lo := FcBspMap.to_metres(d.get("min"))
	var hi := FcBspMap.to_metres(d.get("max"))
	return AABB(lo, hi - lo).abs()


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"water %d, ladders %d, pushes %d, gravity %d, hurt %d, conveyors %d, blocks %d (not run)"
			% [water.size(), ladders.size(), pushes.size(), gravity.size(), hurt.size(),
				conveyors.size(), blocks_skipped],
	])

