extends GSGameCheckSuite

const FcEvents := preload("../game/fc_events.gd")
const FcHitchCvars := preload("../game/fc_hitch_cvars.gd")
const FcKnifeTrail := preload("../game/fc_knife_trail.gd")
const FcScoreWire := preload("../game/fc_score_wire.gd")
const FcHurtVoices := preload("../game/fc_hurt_voices.gd")

## `sv_native_scores` and `cl_native_trails` (the thrown knife's streak), each at 0 against 1: the SCORE and TEAM messages are the
## same bytes, and two knives flown along one path show the same model, glint and ribbon. A missing native class fails.

const DT := 1.0 / 60.0
const FLIGHT_FRAMES := 40
const FRAMES := 90

const SECTIONS := 3
const CHECKS := 11

var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: score messages and knife trails, native against script")
	var was_scores := FcScoreWire.enabled
	var was_trails := FcHitchCvars.native_trails
	_test_scores()
	await _test_knife_trail()
	_test_hurt_looks()
	FcScoreWire.enabled = was_scores
	FcHitchCvars.native_trails = was_trails
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _test_scores() -> void:
	_entered += 1
	var board := GSScoreboard.new()
	var ids: Array[int] = [3, 1, 7, 12]
	for i in ids.size():
		var record := board.join(str(ids[i]), "", 1 + i % 2)
		record.kills = 5 + i
		record.deaths = 2 * i
		record.assists = i
		record.score = 10 - 7 * i
		record.extra = {&"captures": i}
	board.add_team_score(2, 4)
	board.add_team_score(1, -3)

	FcScoreWire.enabled = true
	var wire := FcScoreWire.new()
	var open := wire.open(board, ids)
	_check(open, "gs-sim keeps the scoreboard's table")
	_check(open and wire.score_body() == _script_body(board, ids), "the SCORE body is the script's")
	_check(open and wire.sides_text() == _script_sides(board, ids), "the TEAM text is the script's")
	board.find("7").note_kill(2)
	board.find("1").note_death()
	board.set_team("12", 1)
	board.add_team_score(2, 1)
	_check(open and wire.score_body() == _script_body(board, ids) and wire.sides_text() == _script_sides(board, ids), "and both still are after a kill, a death and a side change")
	FcScoreWire.enabled = false
	_check(not wire.open(board, ids), "sv_native_scores 0 leaves the messages to the script")
	board.free()
	_completed += 1


func _script_body(board: GSScoreboard, ids: Array[int]) -> PackedByteArray:
	var rows: Array[Dictionary] = []
	for id in ids:
		var record := board.find(str(id))
		rows.append({"session_id": id, "kills": record.kills, "deaths": record.deaths,
			"assists": record.assists, "score": record.score, "objectives": FcEvents.objectives_of(record)})
	return FcEvents.write_scores(rows, board.team_scores())


func _script_sides(board: GSScoreboard, ids: Array[int]) -> String:
	var parts := PackedStringArray()
	for id in ids:
		parts.append("%d:%d" % [id, board.find(str(id)).team])
	return ";".join(parts)


func _test_knife_trail() -> void:
	_entered += 1
	var camera := Camera3D.new()
	add_child(camera)
	camera.current = true
	var holders: Array[Node3D] = []
	var trails: Array[Node3D] = []
	for native in [false, true]:
		FcHitchCvars.native_trails = native
		var holder := Node3D.new()
		var model := Node3D.new()
		var trail: Node3D = FcKnifeTrail.new()
		holder.position = Vector3(0, 0, -0.5)
		add_child(holder)
		holder.add_child(model)
		model.add_child(trail)
		trail.set_process(false)
		# The first frame builds the ribbon and reads the switch.
		trail._process(DT)
		holders.append(holder)
		trails.append(trail)
	await get_tree().process_frame
	_check(trails[1]._native != null and trails[0]._native == null, "gs-sim draws the streak with cl_native_trails 1 and not with 0")
	var apart := ""
	var drawn := 0
	for frame in FRAMES:
		for i in 2:
			# Out past the near fade at 24 m/s, then lying still while the streak fades.
			if frame < FLIGHT_FRAMES:
				holders[i].position += Vector3(0.05, 0.02, -0.4)
			trails[i]._process(DT)
		var a := _shown(trails[0])
		var b := _shown(trails[1])
		drawn += 1 if int(a[0]) > 0 else 0
		if apart == "" and not _same(a, b):
			apart = "frame %d: script %s, native %s" % [frame, a, b]
	_check(drawn > FLIGHT_FRAMES / 2, "the knife trails a ribbon in flight (%d frames)" % drawn)
	_check(trails[1]._native != null and apart == "", "model, glint and ribbon match on every frame %s" % apart)
	_completed += 1


## Ribbon surfaces, its box, the glint and the model's scale.
func _shown(trail: Node3D) -> Array:
	var mesh: ImmediateMesh = trail._mesh
	var glint: MeshInstance3D = trail._glint
	var model := trail.get_parent() as Node3D
	var box := mesh.get_aabb() if mesh.get_surface_count() > 0 else AABB()
	return [mesh.get_surface_count(), box, glint.visible, glint.transparency, model.scale]


func _same(a: Array, b: Array) -> bool:
	var box_a: AABB = a[1]
	var box_b: AABB = b[1]
	var scale_a: Vector3 = a[4]
	var scale_b: Vector3 = b[4]
	return a[0] == b[0] and a[2] == b[2] and absf(float(a[3]) - float(b[3])) < 0.01 \
		and box_a.position.distance_to(box_b.position) < 0.02 and box_a.size.distance_to(box_b.size) < 0.02 \
		and scale_a.distance_to(scale_b) < 0.01


class _Hurt:
	extends RefCounted
	var health := 100.0


class _HurtBody:
	extends Node3D
	var player_id := 0
	var health := _Hurt.new()
	var avatar: GSAvatar = null
	func is_alive() -> bool:
		return health.health > 0.0


class _HurtGame:
	extends RefCounted
	var hurt_rules: Object = null
	var people: Array[_HurtBody] = []
	func players() -> Array[_HurtBody]:
		return people


class _HurtEar:
	extends FcHurtVoices
	var heard: Array[String] = []
	func _grunt(player: Object, amount: float, lethal: bool, own: bool) -> void:
		heard.append("%d %s %s %s" % [player.get(&"player_id"), amount, lethal, own])


## Who is heard hurt (a GSSimCrowdLook, API 109): the script's looks against gs-sim's over the same falls in health. An older
## library leaves both to the script.
func _test_hurt_looks() -> void:
	_entered += 1
	var game := _HurtGame.new()
	game.hurt_rules = preload("../game/fc_hurt_rules.gd").new()
	for i in 12:
		var body := _HurtBody.new()
		body.player_id = 10 + i
		game.people.append(body)
	var ears: Array[_HurtEar] = [_HurtEar.new(), _HurtEar.new()]
	ears[0]._native = null
	for ear in ears:
		ear.game = game
		ear.local_fn = func() -> Object: return game.people[2]
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for turn in 200:
		game.hurt_rules.set(&"voice", turn % 50 != 49)
		game.hurt_rules.set(&"others", turn % 40 < 30)
		for body in game.people:
			if rng.randf() < 0.3:
				body.health.health = maxf(rng.randf_range(-20.0, 100.0), 0.0)
		for ear in ears:
			ear.look()
	print("  hurt looks: ", "gs-sim" if ears[1]._native != null else "script on both sides (no GSSimCrowdLook)")
	_check(ears[0].heard.size() > 50, "falls in health are heard", str(ears[0].heard.size()))
	_check(ears[0].heard == ears[1].heard, "and gs-sim's looks hear the same ones")
	_check(ears[0].heard.any(func(line: String) -> bool: return line.ends_with("true")), "your own among them")
	for ear in ears:
		ear.free()
	for body in game.people:
		body.free()
	_completed += 1
