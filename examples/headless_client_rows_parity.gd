extends GSGameCheckSuite

const FcEvents := preload("../game/fc_events.gd")
const FcKnifeTrail := preload("../game/fc_knife_trail.gd")
const FcHurtVoices := preload("../game/fc_hurt_voices.gd")

## gs-sim's SCORE and TEAM messages are the bytes the records say. A thrown knife shows its glint and trails
## a ribbon in flight, and lies still at its own size without either. A missing native class fails.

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
	print("game-fatal-contact: score messages and knife trails")
	_test_scores()
	await _test_knife_trail()
	_test_hurt_looks()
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

	var wire := board.score_table()
	var open := wire != null
	if open:
		wire.seat(PackedInt64Array(ids))
	_check(open, "gs-sim keeps the scoreboard's table")
	_check(open and wire.score_body() == _script_body(board, ids), "the SCORE body is the script's")
	_check(open and wire.sides_text() == _script_sides(board, ids), "the TEAM text is the script's")
	board.find("7").note_kill(2)
	board.find("1").note_death()
	board.set_team("12", 1)
	board.add_team_score(2, 1)
	_check(open and wire.score_body() == _script_body(board, ids) and wire.sides_text() == _script_sides(board, ids), "and both still are after a kill, a death and a side change")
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
	var holder := Node3D.new()
	var model := Node3D.new()
	var trail: Node3D = FcKnifeTrail.new()
	holder.position = Vector3(0, 0, -0.5)
	add_child(holder)
	holder.add_child(model)
	model.add_child(trail)
	trail.set_process(false)
	# The first frame builds the ribbon.
	trail._process(DT)
	await get_tree().process_frame
	_check(trail._native != null and trail._native.has_method(&"fly"), "gs-sim draws the streak")
	var drawn := 0
	var glinted := 0
	var shown: Array = []
	for frame in FRAMES:
		# Out past the near fade at 24 m/s, then lying still while the streak fades.
		if frame < FLIGHT_FRAMES:
			holder.position += Vector3(0.05, 0.02, -0.4)
		trail._process(DT)
		shown = _shown(trail)
		drawn += int(frame < FLIGHT_FRAMES and int(shown[0]) > 0)
		glinted += int(frame < FLIGHT_FRAMES and trail._glint.visible)
	_check(drawn > FLIGHT_FRAMES / 2 and glinted > FLIGHT_FRAMES / 2, "a ribbon and a glint in flight (%d, %d frames)" % [drawn, glinted])
	_check(int(shown[0]) == 0 and not trail._glint.visible and model.visible and model.scale.is_equal_approx(Vector3.ONE),
			"at rest: no ribbon, no glint, the model shown at its own size %s" % str(shown))
	_completed += 1


## Ribbon surfaces, its box, the glint and the model's scale.
func _shown(trail: Node3D) -> Array:
	var mesh: ImmediateMesh = trail._mesh
	var glint: MeshInstance3D = trail._glint
	var model := trail.get_parent() as Node3D
	var box := mesh.get_aabb() if mesh.get_surface_count() > 0 else AABB()
	return [mesh.get_surface_count(), box, glint.visible, glint.transparency, model.scale]


class _Hurt:
	extends RefCounted
	var health := 100.0


class _HurtBody:
	extends Node3D
	var player_id := 0
	var health := _Hurt.new()
	var avatar: GSAvatar = null
	var flinches := 0
	func is_alive() -> bool:
		return health.health > 0.0
	func flinch_seen() -> void:
		flinches += 1


class _HurtGame:
	extends RefCounted
	var hurt_rules: Object = null
	var people: Array[_HurtBody] = []
	func players() -> Array[_HurtBody]:
		return people


class _HurtEar:
	extends FcHurtVoices
	var heard: Array[String] = []
	@warning_ignore("native_method_override")
	@warning_ignore("native_method_override")
	func _grunt(player: Object, amount: float, lethal: bool, own: bool) -> void:
		heard.append("%d %s %s %s" % [player.get(&"player_id"), amount, lethal, own])


## Who is heard hurt (GSSimCrowdLook): against the falls this suite makes, kept here the way a look must see them.
func _test_hurt_looks() -> void:
	_entered += 1
	var game := _HurtGame.new()
	game.hurt_rules = preload("../game/fc_hurt_rules.gd").new()
	for i in 12:
		var body := _HurtBody.new()
		body.player_id = 10 + i
		game.people.append(body)
	var ear := _HurtEar.new()
	ear.game = game
	ear.local_fn = func() -> Object: return game.people[2]
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var want: Array[String] = []
	var kept := {}
	var flinched := 0
	for turn in 200:
		var others := turn % 40 < 30
		game.hurt_rules.set(&"others", others)
		for body in game.people:
			if rng.randf() < 0.3:
				body.health.health = maxf(rng.randf_range(-20.0, 100.0), 0.0)
		ear.look()
		for i in game.people.size():
			var body: _HurtBody = game.people[i]
			var now: float = body.health.health if body.is_alive() else 0.0
			var fell: float = float(kept.get(i, now)) - now
			kept[i] = now
			# Every fall a body lives through flinches it, whatever the voice rules say.
			if fell >= 0.01 and now > 0.0:
				flinched += 1
			if fell >= 0.01 and (i == 2 or others):
				want.append("%d %s %s %s" % [body.player_id, fell, now <= 0.0, i == 2])
	_check(ear.heard.size() > 50, "falls in health are heard", str(ear.heard.size()))
	_check(ear.heard == want, "exactly the ones that happened")
	var seen := 0
	for body in game.people:
		seen += body.flinches
	_check(flinched > 50 and seen == flinched, "every body that lived through a fall flinched", "%d of %d" % [seen, flinched])
	_check(ear.heard.any(func(line: String) -> bool: return line.ends_with("true")), "your own among them")
	ear.free()
	for body in game.people:
		body.free()
	_completed += 1
