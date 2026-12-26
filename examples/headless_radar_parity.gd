extends GSGameCheckSuite

const Dots := preload("../game/fc_hud_radar_dots.gd")
const MapMesh := preload("../game/fc_hud_radar_map.gd")
const FcPlayer := preload("../game/fc_player.gd")

## The radar's native half (gs-sim's [code]GSSimRadar[/code]) against its script: the dot buffer over seeded players
## (fire counts that wrap, gaps that forget them, shots, deaths, floors, both shapes) to the bit, and the footprint
## mesh of seeded solids with equal heights. Without the library only the script's own wrap and gap rules are checked.

const PLAYERS := 40
const FRAMES := 600
const SEED := 4242


class MapStub extends RefCounted:
	var boxes: Array[AABB] = []
	var collision_root: Node3D = null

	func is_imported() -> bool:
		return collision_root != null


var _players: Array[FcPlayer] = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("FC — radar: native and script agree")
	for i in PLAYERS:
		var p := FcPlayer.new()
		p.player_id = i + 1
		p.team = i % 2
		p.mirrored = true
		p.controller = GSFpsController.new()
		p.health = GSHealth.new()
		_players.append(p)
	var native := ClassDB.class_exists(&"GSSimRadar")
	if not native:
		print("gs-sim has no radar class: only the script lane is exercised")
	_check_shots()
	if native:
		_check_dots()
		var rng := RandomNumberGenerator.new()
		rng.seed = SEED
		_check_mesh("boxes", _boxes(rng))
		var brushes := _brushes(rng)
		add_child(brushes.collision_root)
		_check_mesh("brushes", brushes)
		brushes.collision_root.free()
	for p in _players:
		p.controller.free()
		p.health.free()
		p.free()
	_report(6 if native else 2)


## A shot shows the shooter, a wrap of the wire count included, and a gap forgets everyone.
func _check_shots() -> void:
	Dots.native_enabled = false
	var dots := Dots.new()
	var two: Array[FcPlayer] = [_players[1], _players[2]]
	for p in two:
		p.mirror_fire_seq = 15
		p.controller.state.position = Vector3(1.0, 0.0, 1.0)
	var view := _view(RandomNumberGenerator.new(), 1.0)
	view[Dots.View.ALWAYS] = 0.0
	view[Dots.View.ENEMY_ON] = 1.0
	view[Dots.View.SIDED] = 0.0
	dots.frame(two, view, PackedStringArray())
	for p in two:
		p.mirror_fire_seq = 0
	view[Dots.View.NOW] = 1.1
	dots.frame(two, view, PackedStringArray())
	_check(dots.count == 2, "a count that wraps to 0 is a shot", "%d dots" % dots.count)
	dots.clear()
	for p in two:
		p.mirror_fire_seq = 3
	view[Dots.View.NOW] = 9.0
	dots.frame(two, view, PackedStringArray())
	_check(dots.count == 0, "counts after a gap are no shots", "%d dots" % dots.count)
	Dots.native_enabled = true


func _check_dots() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var theirs := Dots.new()
	var ours := Dots.new()
	var silent := PackedStringArray(["knife"])
	var now := 1.0
	var diff := 0
	var drawn := 0
	var first := ""
	for f in FRAMES:
		now += 0.7 if rng.randf() < 0.02 else 1.0 / 60.0
		for p in _players:
			_step(rng, p)
		var view := _view(rng, now)
		Dots.native_enabled = true
		var got := theirs.frame(_players, view, silent).to_byte_array()
		Dots.native_enabled = false
		var want := ours.frame(_players, view, silent).to_byte_array()
		drawn += ours.count
		if theirs.count != ours.count or got != want:
			diff += 1
			if first == "":
				first = "frame %d: %d native dots, %d script, %d and %d bytes" % [f, theirs.count, ours.count, got.size(), want.size()]
	Dots.native_enabled = true
	_check(drawn > FRAMES, "the seeded frames draw dots", "%d" % drawn)
	_check(diff == 0, "the dot buffer equals the script's to the bit", "%d frames differ; %s" % [diff, first])


func _step(rng: RandomNumberGenerator, p: FcPlayer) -> void:
	var state := p.controller.state
	state.position = Vector3(rng.randf_range(-40.0, 40.0), rng.randf_range(-6.0, 6.0), rng.randf_range(-40.0, 40.0))
	state.yaw = rng.randf_range(-PI, PI)
	if rng.randf() < 0.15:
		p.mirror_fire_seq = (p.mirror_fire_seq + 1) % 16
	p.mirror_weapon = &"knife" if rng.randf() < 0.1 else &"rifle"
	p.health.alive = rng.randf() > 0.05


func _view(rng: RandomNumberGenerator, now: float) -> PackedFloat64Array:
	var view := PackedFloat64Array()
	view.resize(Dots.View.COUNT)
	var values := {
		Dots.View.NOW: now, Dots.View.EYE_Y: rng.randf_range(-2.0, 2.0), Dots.View.YAW: rng.randf_range(-PI, PI),
		Dots.View.PPM: 3.0, Dots.View.HALF_W: 100.0, Dots.View.HALF_H: 80.0, Dots.View.CIRCLE: float(rng.randf() < 0.5),
		Dots.View.VIEWER_ID: 1, Dots.View.SIDED: float(rng.randf() < 0.8), Dots.View.TEAM_ON: float(rng.randf() < 0.9),
		Dots.View.ENEMY_ON: float(rng.randf() < 0.9), Dots.View.ALWAYS: float(rng.randf() < 0.2),
		Dots.View.SHOT_TIME: 2.0, Dots.View.SHOT_FADE: 0.5, Dots.View.FLOOR_BAND: 2.5, Dots.View.FLOOR_ALPHA: 0.4,
		Dots.View.MARGIN: 10.0, Dots.View.TEAM_G: 1.0, Dots.View.ENEMY_R: 1.0, Dots.View.FIRE_WRAP: 16,
	}
	for key: int in values:
		view[key] = values[key]
	return view


## Boxes on a few shared heights, so the order of equals shows.
func _boxes(rng: RandomNumberGenerator) -> MapStub:
	var map := MapStub.new()
	for i in 200:
		map.boxes.append(AABB(Vector3(rng.randi_range(-30, 30), 0.0, rng.randi_range(-30, 30)),
				Vector3(rng.randi_range(0, 6), rng.randi_range(1, 3), rng.randi_range(0, 6))))
	return map


func _brushes(rng: RandomNumberGenerator) -> MapStub:
	var map := MapStub.new()
	map.collision_root = Node3D.new()
	for i in 60:
		var shape := CollisionShape3D.new()
		var points := PackedVector3Array()
		for k in 8:
			points.push_back(Vector3(rng.randf_range(0.0, 4.0), float(rng.randi_range(0, 2)), rng.randf_range(0.0, 4.0)))
		var hull := ConvexPolygonShape3D.new()
		hull.points = points
		shape.shape = hull
		shape.position = Vector3(rng.randf_range(-30.0, 30.0), 0.0, rng.randf_range(-30.0, 30.0))
		shape.rotation.y = rng.randf_range(-PI, PI)
		map.collision_root.add_child(shape)
	return map


func _check_mesh(what: String, map: MapStub) -> void:
	var built: Array[PackedByteArray] = []
	for with_native: bool in [true, false]:
		var mesh := MapMesh.new()
		if not with_native:
			mesh._native = null
		mesh.sync(map)
		while not mesh._todo.is_empty():
			mesh.sync(map)
		var bytes := PackedByteArray()
		for part: MeshInstance2D in [mesh._fill, mesh._lines]:
			if part.mesh != null:
				var arrays := (part.mesh as ArrayMesh).surface_get_arrays(0)
				for k: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_INDEX]:
					bytes.append_array(var_to_bytes(arrays[k]))
		built.append(bytes)
		mesh.free()
	_check(not built[0].is_empty() and built[0] == built[1], "the %s footprint mesh equals the script's" % what,
			"%d and %d bytes" % [built[0].size(), built[1].size()])
