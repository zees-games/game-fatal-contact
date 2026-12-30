extends GSGameCheckSuite

const FcContent := preload("../game/fc_content.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcShotStats := preload("../game/fc_shot_stats.gd")
const FcPlayerTunables := preload("../game/fc_player_tunables.gd")

## Hitscan pellets walk in GameSpice Sim (GSSimCombatShots, behind GSCombatManager.resolve_shot): over fans, walls, sheets,
## panes, spreads and rewound targets a shot resolved twice answers the same to the bit, and GSSimUnlagRing what was recorded.

const TICK_RATE := FcContent.TICK_RATE
const SHOOTER := 1
const STANDING := 2
const CROUCHED := 3
const BEHIND := 4
const SHIELD := 5
## Pellets per fan side: a FAN x FAN grid over +-SPAN degrees.
const FAN := 13
const SPAN := 5.0

const CHECKS := 28
const SECTIONS := 12

var _entered := 0
var _completed := 0
var _game: FcGame = null
## Called before each resolve of a comparison (a pane mended), when valid.
var _before_trace := Callable()


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact headless native shots")
	await _boot()
	_plain()
	_crouched()
	_wall()
	_ricochet()
	_two_walls()
	_sheet()
	_pane()
	_spread()
	_lagcomp()
	_unlag_rings()
	_at_the_muzzle()
	_misses()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _boot() -> void:
	_game = FcGame.new()
	_game.name = "Arena"
	_game.tick_rate = TICK_RATE
	_game.score_limit = 0
	_game.time_limit_sec = 0.0
	_game.headless = true
	_game.is_authority = true
	_game.register_service = false
	add_child(_game)
	var map := FcMap.new()
	map.id = &"native_shots_lane"
	map.display_name = "native_shots_lane"
	map.extent = 150.0
	map.wall_height = 8.0
	var _p: RefCounted = map.add_perimeter()
	for i in 5:
		var _s: RefCounted = map.add_spawn(Transform3D(Basis(), Vector3(4.0 * i, 0.05, 0.0)))
	var ready := _game.setup(map)
	_check(ready.ok, "Fatal Contact sets up", str(ready.error))
	_game.match_node.rules.warmup_sec = 0.0
	_game.match_node.rules.countdown_sec = 0.0
	for id in [SHOOTER, STANDING, CROUCHED, BEHIND, SHIELD]:
		var _a := _game.add_player(id, "P%d" % id)
	_game.start(0)
	_game.tick({})
	var tick: int = _game.current_tick()
	_spawn(SHOOTER, Vector3(0.0, 0.05, 0.0), tick)
	_spawn(STANDING, Vector3(0.0, 0.05, -8.0), tick)
	_spawn(CROUCHED, Vector3(6.0, 0.05, -10.0), tick)
	_spawn(SHIELD, Vector3(-6.0, 0.05, -9.0), tick)
	_spawn(BEHIND, Vector3(-6.0, 0.05, -11.0), tick)
	for _i in 24:
		_game.tick({})
	await get_tree().physics_frame
	_check(_game.combat._tracer == null, "no tracer is set: pellets walk in GameSpice Sim")
	# A resolve applies its damage: nobody may die between two of them, nor a shot be moved to its shooter's eye.
	_game.combat.config.max_origin_error = 1000.0
	# Hundreds of shots in one tick: the rate limit is not what is tested.
	_game.combat.config.shots_per_second = 1000000.0
	_game.combat._make_limiter()
	for id in [SHOOTER, STANDING, CROUCHED, BEHIND, SHIELD]:
		_game.player_for(id).health.invulnerable = true


func _spawn(id: int, at: Vector3, tick: int) -> void:
	var p: FcPlayer = _game.player_for(id)
	p.spawn(Transform3D(Basis(), at), tick)


func _section(title: String) -> void:
	_entered += 1
	print("")
	print("-- %s" % title)


func _plain() -> void:
	_section("a fan over a standing target, no penetration")
	var shot := _shot_at(STANDING, 1.2, null)
	_compare("standing", shot)
	_completed += 1


func _crouched() -> void:
	_section("a fan over a crouch-fitted target")
	var p: FcPlayer = _game.player_for(CROUCHED)
	p.fit_hitboxes_to_crouch(0.6)
	_compare("crouched", _shot_at(CROUCHED, 0.8, null))
	p.fit_hitboxes_to_crouch(0.0)
	_completed += 1


func _wall() -> void:
	_section("a wood wall with two bodies behind it, penetrating round")
	var flat := _game.combat.trace as GSTraceFlat
	_check(flat != null, "the headless trace is flat")
	if flat == null:
		return
	var boxes_was := flat.boxes.duplicate()
	var mats_was := flat.box_materials.duplicate()
	var _w: RefCounted = flat.add_box(AABB(Vector3(-9.0, 0.0, -6.15), Vector3(6.0, 4.0, 0.3)), &"wood")
	var pen := GSPenetration.new()
	pen.power = 1.6
	pen.materials = {&"wood": 1.0}
	pen.max_depth = 1.0
	pen.body_cost = 0.3
	pen.speed = 900.0
	pen.reference_speed = 850.0
	pen.min_damage = 0.2
	pen.max_passes = 4
	var shot := _shot_at(SHIELD, 1.1, pen)
	_compare("wall", shot)
	_check(not shot.penetrations.is_empty(), "the wall fan passes the wall", "%d passes" % shot.penetrations.size())
	flat.boxes.assign(boxes_was)
	flat.box_materials.assign(mats_was)
	_completed += 1


func _ricochet() -> void:
	_section("a grazing metal wall, ricochets on")
	var flat := _game.combat.trace as GSTraceFlat
	if flat == null:
		return
	var boxes_was := flat.boxes.duplicate()
	var mats_was := flat.box_materials.duplicate()
	# A metal wall along the lane, left of the shooter: a fan aimed just inside it grazes and bounces.
	var _w: RefCounted = flat.add_box(AABB(Vector3(-1.4, 0.0, -30.0), Vector3(0.3, 4.0, 29.0)), &"metal")
	var combat := _game.combat
	var ricochet_was := combat.ricochet_enabled
	combat.ricochet_enabled = true
	var pen := GSPenetration.new()
	pen.power = 0.2
	pen.materials = {&"metal": 8.0}
	pen.ricochet_materials = PackedStringArray(["metal"])
	pen.ricochet_angle = 25.0
	pen.ricochet_keep = 0.6
	pen.max_ricochets = 2
	var shooter: FcPlayer = _game.player_for(SHOOTER)
	var shot := _shot(shooter.muzzle_position(), Vector3(-0.12, 0.0, -1.0).normalized(), pen)
	_compare("ricochet", shot)
	_check(not shot.ricochets.is_empty(), "the grazing fan bounces", "%d bounces" % shot.ricochets.size())
	combat.ricochet_enabled = ricochet_was
	flat.boxes.assign(boxes_was)
	flat.box_materials.assign(mats_was)
	_completed += 1


func _two_walls() -> void:
	_section("two wood walls in a row, bodies behind, penetrating round")
	var flat := _game.combat.trace as GSTraceFlat
	var boxes_was := flat.boxes.duplicate()
	var mats_was := flat.box_materials.duplicate()
	var _a: RefCounted = flat.add_box(AABB(Vector3(-9.0, 0.0, -4.1), Vector3(6.0, 4.0, 0.2)), &"wood")
	var _b: RefCounted = flat.add_box(AABB(Vector3(-9.0, 0.0, -6.6), Vector3(6.0, 4.0, 0.25)), &"wood")
	var pen := _wood_round(2.4)
	var shot := _shot_at(SHIELD, 1.1, pen)
	_compare("two walls", shot)
	var per_pellet := {}
	for p: Dictionary in shot.penetrations:
		per_pellet[p["pellet"]] = int(per_pellet.get(p["pellet"], 0)) + 1
	var most := 0
	for n: int in per_pellet.values():
		most = maxi(most, n)
	_check(most >= 2, "a pellet passes both walls", "%d passes, at most %d by one pellet" % [shot.penetrations.size(), most])
	flat.boxes.assign(boxes_was)
	flat.box_materials.assign(mats_was)
	_completed += 1


func _sheet() -> void:
	_section("a one-sided sheet (no far face; sheet_thickness invents one)")
	var flat := _game.combat.trace as GSTraceFlat
	var faced := _faced(flat)
	faced.sheet_box = faced.boxes.size()
	var _s: RefCounted = faced.add_box(AABB(Vector3(-3.0, 0.0, -5.05), Vector3(6.0, 4.0, 0.05)), &"sheet_metal")
	var combat := _game.combat
	var sheets_was := combat.sheet_thickness.duplicate()
	combat.sheet_thickness[&"sheet_metal"] = 0.004
	combat.trace = faced
	var pen := GSPenetration.new()
	pen.power = 1.0
	pen.materials = {&"sheet_metal": 2.0}
	pen.max_depth = 1.0
	pen.body_cost = 0.3
	pen.max_passes = 3
	var shot := _shot_at(STANDING, 1.2, pen)
	_compare("sheet", shot)
	var sheets := 0
	for p: Dictionary in shot.penetrations:
		sheets += 1 if p["sheet"] else 0
	_check(sheets > 0, "the fan passes the sheet as a sheet", "%d sheet passes of %d" % [sheets, shot.penetrations.size()])
	combat.trace = flat
	combat.sheet_thickness = sheets_was
	_completed += 1


func _pane() -> void:
	_section("a breakable pane across half the fan")
	var flat := _game.combat.trace as GSTraceFlat
	var faced := _faced(flat)
	faced.pane_box = faced.boxes.size()
	# Left of the line of fire only: the fan is about 0.7 m across here, so half its pellets meet the glass.
	var _p: RefCounted = faced.add_box(AABB(Vector3(-1.0, 0.0, -4.005), Vector3(1.0, 3.0, 0.005)), &"glass")
	faced.pane = Pane.new()
	var combat := _game.combat
	combat.trace = faced
	_before_trace = func() -> void: faced.pane.mend(70.0)
	var shot := _shot_at(STANDING, 1.2, null)
	_compare("pane", shot)
	_before_trace = Callable()
	_check(faced.pane.hits > 0 and faced.pane.hits < shot.pellets.size(), "the pane takes its half of the pellets",
		"%d pane hits of %d pellets, broken %s" % [faced.pane.hits, shot.pellets.size(), faced.pane.is_broken()])
	combat.trace = flat
	faced.pane.free()
	_completed += 1


func _spread() -> void:
	_section("seeded shotgun spreads: 12 pellets in a 4 degree cone, four targets")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var crouched: FcPlayer = _game.player_for(CROUCHED)
	crouched.fit_hitboxes_to_crouch(1.0)
	var targets := [[STANDING, 1.0, null], [CROUCHED, 0.6, null], [SHIELD, 1.3, _wood_round(1.0)], [BEHIND, 0.9, _wood_round(1.6)]]
	for t: Array in targets:
		var shooter: FcPlayer = _game.player_for(SHOOTER)
		var target: FcPlayer = _game.player_for(t[0])
		var origin := shooter.muzzle_position()
		var aim := target.global_position + Vector3.UP * float(t[1]) * FcPlayerTunables.body_scale()
		var shot := _shot(origin, (aim - origin).normalized(), t[2])
		shot.pellets.clear()
		var right := shot.direction.cross(Vector3.UP).normalized()
		var up := right.cross(shot.direction).normalized()
		for i in 12:
			var spin := rng.randf() * TAU
			var off := tan(deg_to_rad(4.0)) * sqrt(rng.randf())
			shot.pellets.append((shot.direction + (right * cos(spin) + up * sin(spin)) * off).normalized())
		shot.pellet_count = shot.pellets.size()
		_compare("spread at P%d" % t[0], shot)
	crouched.fit_hitboxes_to_crouch(0.0)
	_completed += 1


## Lag compensation's rewind moves the bodies and refits their crouch before the pellets: the native
## poses must read both. Twelve recorded ticks of P2 strafing right 0.25 m a tick while crouching in.
func _lagcomp() -> void:
	_section("lag comp: a strafing, crouching target rewound to fractional view ticks")
	var p: FcPlayer = _game.player_for(STANDING)
	var now: int = _game._tick
	var start := p.global_position
	var crouch_was: float = p.controller.state.crouch_fraction
	for k in 12:
		var t := now - 11 + k
		p.global_position = start + Vector3.RIGHT * 0.25 * float(t - now)
		p.controller.state.crouch_fraction = clampf(0.15 * float(k), 0.0, 1.0) if t < now else crouch_was
		_game._tick = t
		_record_ring()
	_game._tick = now
	p.global_position = start
	p.controller.state.crouch_fraction = crouch_was
	var hits := 0
	for view in [float(now) - 9.5, float(now) - 4.6]:
		var then: Vector3 = _game.unlag_position_at(STANDING, view)
		var shooter: FcPlayer = _game.player_for(SHOOTER)
		var origin := shooter.muzzle_position()
		var aim := then + Vector3.UP * 0.7 * FcPlayerTunables.body_scale()
		var shot := _shot(origin, (aim - origin).normalized(), null)
		_compare("rewound to %.1f" % (view - float(now)), shot, view)
		for d in shot.damages:
			hits += 1 if d.victim == STANDING else 0
	_check(hits > 0 and p.global_position == start, "the rewound fans hit P2 where it was, and it is put back",
		"%d hits on P2" % hits)
	_completed += 1


## A near target strafing and crouching and a far one teleporting, recorded into GSSimUnlagRing: every view a 0 to 400 ms
## ping names answers the feet and crouch that were recorded (nothing from before a teleport), and a shot aimed there hits.
func _unlag_rings() -> void:
	_section("lag-comp ring: the recorded feet, near and far, across pings")
	var near: FcPlayer = _game.player_for(STANDING)
	var far: FcPlayer = _game.player_for(BEHIND)
	var near_was := near.global_position
	var far_was := far.global_position
	var crouch_was: float = near.controller.state.crouch_fraction
	var far_now := Vector3(8.0, 0.05, -70.0)
	var tick_was: int = _game._tick
	var now: int = tick_was + 200
	var span := 40
	var near_feet := PackedVector3Array()
	var far_feet := PackedVector3Array()
	var crouches := PackedFloat64Array()
	for k in span:
		var back := float(span - 1 - k)
		_game._tick = now - span + 1 + k
		near.global_position = near_was + Vector3.LEFT * 0.3 * back
		near.controller.state.crouch_fraction = clampf(fmod(0.13 * float(k), 1.4), 0.0, 1.0)
		far.global_position = far_now + Vector3.RIGHT * 0.2 * back + (Vector3.LEFT * 15.0 if k < 20 else Vector3.ZERO)
		# As the game moves a player: the ring reads the state's own row, and only a write to the state says it is out of date.
		far.controller.state.position = far.global_position
		var _n := near_feet.append(near.global_position)
		var _f := far_feet.append(far.global_position)
		var _c := crouches.append(near.controller.state.crouch_fraction)
		_record_ring()
	_game._tick = now
	near.global_position = near_was
	near.controller.state.crouch_fraction = crouch_was
	far.global_position = far_now
	far.controller.state.position = far_now
	var wrong := ""
	var hits := {STANDING: 0, BEHIND: 0}
	var cut_views := 0
	for ping_ms: float in [0.0, 15.0, 33.0, 50.0, 80.0, 120.0, 180.0, 250.0, 400.0]:
		var view := float(now) - ping_ms / 1000.0 * float(TICK_RATE) - 0.37
		var at := view - float(now - span + 1)
		var i := int(at)
		for id: int in [STANDING, BEHIND]:
			var rows: PackedVector3Array = near_feet if id == STANDING else far_feet
			var want := rows[i].lerp(rows[i + 1], at - float(i))
			var then: Variant = _game.unlag_position_at(id, view)
			# The far one teleports at row 20, which clears its ring: a view before that finds nothing.
			if id == BEHIND and i < 20:
				cut_views += 1
				if then != null:
					wrong = "P%d at %.2f: %s from before its teleport" % [id, view - float(now), then]
				continue
			if then == null or (then as Vector3).distance_to(want) >= 0.001:
				wrong = "P%d at %.2f: %s, not %s" % [id, view - float(now), then, want]
				continue
			var shooter: FcPlayer = _game.player_for(SHOOTER)
			var origin := shooter.muzzle_position()
			var aim: Vector3 = then + Vector3.UP * 0.7 * FcPlayerTunables.body_scale()
			for row in _outputs(_shot(origin, (aim - origin).normalized(), null), view)[0]:
				hits[id] += 1 if row[1] == id else 0
		var crouch := lerpf(crouches[i], crouches[i + 1], at - float(i))
		if absf(_game.unlag_crouch_at(STANDING, view) - crouch) > 0.001:
			wrong = "crouch at %.2f: %.3f, not %.3f" % [view - float(now), _game.unlag_crouch_at(STANDING, view), crouch]
	var before: Variant = _game.unlag_position_at(STANDING, float(now - span - 3))
	_game._tick = tick_was
	far.global_position = far_was
	far.controller.state.position = far_was
	_check(_game._unlag_native != null and wrong == "" and cut_views > 0,
		"the ring answers the recorded feet and crouch at every view, and nothing from before a teleport", "%s, %d cut views" % [wrong, cut_views])
	_check(before == null, "a view before the history finds nothing", str(before))
	_check(hits[STANDING] > 0 and hits[BEHIND] > 0, "fans rewound to the ring's feet hit, near and far", str(hits))
	_completed += 1


## Bodies holding the muzzle: a shot leaves the ones it passes through, at every level, and hurts none of them.
func _at_the_muzzle() -> void:
	_section("shots from inside a team-mate and an enemy, at every pass-through level")
	var combat := _game.combat
	var level_was: int = combat.rules.pass_through_level()
	var teams_was := {}
	for id: int in [SHOOTER, SHIELD, BEHIND, STANDING]:
		teams_was[id] = _game.player_for(id).team
		_game.player_for(id).team = 2 if id == STANDING else 1
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var diff := ""
	var passed := 0
	var walked := 0
	for n in 90:
		combat.rules.set_pass_through_level(n % 3)
		var host: FcPlayer = _game.player_for([SHIELD, STANDING, BEHIND][n / 3 % 3])
		var origin := host.global_position + Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(0.3, 1.5), rng.randf_range(-0.3, 0.3))
		var to: FcPlayer = _game.player_for([BEHIND, CROUCHED, SHIELD][n % 7 % 3])
		var shot := _shot(origin, (to.global_position + Vector3.UP * 0.9 - origin).normalized(), _wood_round(1.6) if n % 2 == 0 else null)
		var left := combat.pass_through_sets(shot)
		passed += left.size()
		var want := _outputs(shot, -1.0)
		var got := _outputs(shot, -1.0)
		walked += shot.impacts.size()
		var d := _first_difference(want, got)
		for set_node in left:
			for row: Array in got[0]:
				if row[1] == combat._entity_id_of(set_node.entity_owner()):
					d = "P%d was hit, and the shot passes through it" % row[1]
		if d != "" and diff == "":
			diff = "shot %d: %s" % [n, d]
	combat.rules.set_pass_through_level(level_was)
	for id: int in teams_was:
		_game.player_for(id).team = teams_was[id]
	_check(diff == "" and passed > 10 and walked > 0, "at the muzzle: a body passed through is never hit, and every shot repeats",
		"%d bodies passed, %d impacts%s" % [passed, walked, "" if diff == "" else "; " + diff])
	_completed += 1


## Why a shot missed (fc_shot_stats.gd): every class is filed, and never against the dead.
func _misses() -> void:
	_section("the class of a miss, one player dead")
	var combat := _game.combat
	var tick: int = _game.current_tick()
	var dead := _game.player_for(CROUCHED)
	var alive_was: bool = dead.health.alive
	dead.health.alive = false
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	var stats := _game.shot_stats
	var wrong := 0
	var classes := {}
	for n in 400:
		var attacker: int = [SHOOTER, STANDING, BEHIND][n % 3]
		var from: FcPlayer = _game.player_for(attacker)
		var to: FcPlayer = _game.player_for([SHOOTER, STANDING, CROUCHED, BEHIND, SHIELD][rng.randi_range(0, 4)])
		var origin := from.muzzle_position()
		var aim := to.global_position + Vector3(rng.randf_range(-0.6, 0.6), rng.randf_range(0.5, 1.5), rng.randf_range(-0.6, 0.6))
		if to == from:
			aim = origin + Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0))
		var shot := _shot(origin, (aim - origin).normalized(), null)
		shot.attacker = attacker
		shot.tick = tick
		var _o := _outputs(shot, -1.0)
		if n % 4 == 0:
			# Stopped short, as by a wall: the class a clear lane never gives.
			shot.impacts.clear()
			for pellet: Vector3 in shot.pellets:
				shot.impacts.append(origin + pellet)
		var filed := _miss_of(stats, shot)
		classes[filed[0]] = true
		if filed[1] != null and int(filed[1]["victim"]) in [CROUCHED, attacker]:
			wrong += 1
	dead.health.alive = alive_was
	stats.reset()
	_check(wrong == 0, "misses: nobody dead or shooting is named", "%d wrong" % wrong)
	_check(classes.size() == 3 and not classes.has("none"), "misses: every class was seen",
		"classes %s" % str(classes.keys()))
	_completed += 1


## [class, the on-line log entry or null] of [param shot] filed as a miss.
static func _miss_of(stats: FcShotStats, shot: GSShot) -> Array:
	stats.reset()
	stats._on_resolved(shot)
	var row := stats.row(shot.attacker)
	for kind: String in ["miss_aim", "miss_blocked", "miss_on_line"]:
		if row[kind] == 1:
			return [kind, stats.on_line_log[0] if not stats.on_line_log.is_empty() else null]
	return ["none", null]


func _wood_round(power: float) -> GSPenetration:
	var pen := GSPenetration.new()
	pen.power = power
	pen.materials = {&"wood": 1.0}
	pen.max_depth = 1.0
	pen.body_cost = 0.3
	pen.speed = 900.0
	pen.reference_speed = 850.0
	pen.min_damage = 0.2
	pen.max_passes = 4
	return pen


## A copy of [param flat] that can hold a one-sided sheet and a pane.
func _faced(flat: GSTraceFlat) -> FacedTrace:
	var faced := FacedTrace.new()
	faced.floor_y = flat.floor_y
	faced.boxes.assign(flat.boxes)
	faced.box_materials.assign(flat.box_materials)
	faced.native = flat.native
	faced.repack()
	return faced


## The flat trace with two test fixtures: box [member sheet_box] answers only on its +Z face (a ray
## from behind finds no far face), and box [member pane_box]'s hits carry [member pane] as the collider.
class FacedTrace extends GSTraceFlat:
	var sheet_box := -1
	var pane_box := -1
	var pane: Node = null

	func _world_ray(from: Vector3, direction: Vector3, max_distance: float) -> GSHitbox.Hit:
		var hit := super(from, direction, max_distance)
		if not hit.ok():
			return hit
		if sheet_box >= 0 and boxes[sheet_box].grow(0.0001).has_point(hit.point) and hit.normal != Vector3.BACK:
			return GSHitbox.Hit.new()
		if pane_box >= 0 and boxes[pane_box].grow(0.0001).has_point(hit.point):
			hit.collider = pane
		return hit


## gs-combat's pane contract: hurt() and is_broken().
class Pane extends Node:
	var health := 0.0
	var hits := 0

	func mend(to: float) -> void:
		health = to
		hits = 0

	func hurt(amount: float, _point: Vector3, _kind: StringName) -> void:
		health -= amount
		hits += 1

	func is_broken() -> bool:
		return health <= 0.0


## Files where everyone stands now under the game's own tick, as gs-sim's driver does each tick.
func _record_ring() -> void:
	var ring: Object = _game._unlag_ring()
	ring.set_history(_game.unlag_history())
	ring.record_all(_game._tick, _game.state_table(), _game._players, FcGame.TELEPORT_CUT)


func _shot_at(victim: int, height: float, pen: GSPenetration) -> GSShot:
	var shooter: FcPlayer = _game.player_for(SHOOTER)
	var target: FcPlayer = _game.player_for(victim)
	var origin := shooter.muzzle_position()
	var aim := target.global_position + Vector3.UP * height * FcPlayerTunables.body_scale()
	return _shot(origin, (aim - origin).normalized(), pen)


func _shot(origin: Vector3, direction: Vector3, pen: GSPenetration) -> GSShot:
	var shot := GSShot.new()
	shot.weapon_id = &"parity"
	shot.attacker = SHOOTER
	shot.tick = _game.current_tick()
	shot.origin = origin
	shot.direction = direction
	shot.damage = 30.0
	shot.max_range = 120.0
	shot.penetration = pen
	var right := direction.cross(Vector3.UP).normalized()
	for i in FAN:
		for j in FAN:
			var yaw := deg_to_rad(lerpf(-SPAN, SPAN, float(i) / float(FAN - 1)))
			var pitch := deg_to_rad(lerpf(-SPAN, SPAN, float(j) / float(FAN - 1)))
			shot.pellets.append(direction.rotated(Vector3.UP, yaw).rotated(right, pitch).normalized())
	shot.pellet_count = shot.pellets.size()
	return shot


## Resolves [param shot] twice and checks both answered the same, and something.
func _compare(label: String, shot: GSShot, view_tick := -1.0) -> void:
	var want := _outputs(shot, view_tick)
	var got := _outputs(shot, view_tick)
	var diff := _first_difference(want, got)
	_check(diff == "" and not (got[1] as Array).is_empty(), "%s: a shot resolved twice gives the same hits, damage and passes" % label,
		"%d damages, %d impacts, %d passes, %d bounces%s" % [
			(got[0] as Array).size(), (got[1] as Array).size(), (got[2] as Array).size(), (got[3] as Array).size(),
			"" if diff == "" else "; " + diff])


## [damages as value rows, impacts, penetrations, ricochets] of [param shot], rewound to [param view_tick] when it is not negative.
func _outputs(shot: GSShot, view_tick: float) -> Array:
	shot.damages.clear()
	shot.impacts.clear()
	shot.penetrations.clear()
	shot.ricochets.clear()
	if _before_trace.is_valid():
		_before_trace.call()
	_game._unlag_shooter = shot.attacker
	var _done := _game.combat.resolve_shot(shot, view_tick)
	var rows: Array = []
	for d in shot.damages:
		rows.append([d.attacker, d.victim, d.base_amount, d.amount, d.hit_group, d.limb, d.point, d.direction,
			d.distance, d.weapon_id, d.tick, d.type, d.context])
	return [rows, shot.impacts.duplicate(), shot.penetrations.duplicate(true), shot.ricochets.duplicate(true)]


static func _first_difference(want: Array, got: Array) -> String:
	var names := ["damage", "impact", "pass", "ricochet"]
	for k in names.size():
		var a: Array = want[k]
		var b: Array = got[k]
		if a.size() != b.size():
			return "%s count %d then %d" % [names[k], a.size(), b.size()]
		for i in a.size():
			if a[i] != b[i]:
				return "%s %d: %s then %s" % [names[k], i, var_to_str(a[i]), var_to_str(b[i])]
	return ""
