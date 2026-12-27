extends GSGameCheckSuite

const FcPlayer := preload("../game/fc_player.gd")

## A respawn is a teleport: the body, its bubble and its beacon are not drawn on the way from the death spot (fc-respawn-teleport-interp-glide-1).
## gs-net's interpolator cuts a jump over [member GSNetConfig.teleport_distance] to one tick, and a remote player the snapshot made alive again
## draws nothing until its body reaches the spawn. Run: [code]godot --headless --path . res://examples/headless_respawn_glide.tscn[/code]

const SECTIONS := 5
const CHECKS := 27

var _entered := 0
var _completed := 0
var _root: Node3D = null
const DEATH := Vector3(10.0, 1.0, 0.0)
const SPAWN := Vector3(-90.0, 1.0, 40.0)


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	print("game-fatal-contact: a respawn is drawn at the spawn, not glided to")
	_run.call_deferred()


func _section(title: String) -> void:
	_entered += 1
	print("")
	print(title)


func _done() -> void:
	_completed += 1


func _interp(teleport: float, native: bool) -> GSNetInterpolator:
	var config := GSNetConfig.new()
	config.tick_rate = 66
	config.snapshot_rate = 22
	config.interpolation_buffer = 2.0
	config.teleport_distance = teleport
	config.sim_interp = native
	config.sim_interp_tracks_only = native
	return GSNetInterpolator.new(config)


func _x_at(interp: GSNetInterpolator, tick: float) -> float:
	var v: Dictionary = interp.sample(7, tick + interp.delay_ticks())
	return (v[&"net_position"] as Vector3).x if v.has(&"net_position") else NAN


## One death spot, a long snapshot gap (server lag), then the spawn: where is the body drawn in the middle of the gap?
func _glide(interp: GSNetInterpolator) -> Array[float]:
	interp.push(7, 100, {&"net_position": DEATH, &"net_alive": false})
	interp.push(7, 103, {&"net_position": DEATH, &"net_alive": false})
	interp.push(7, 200, {&"net_position": SPAWN, &"net_alive": true})
	interp.push(7, 203, {&"net_position": SPAWN, &"net_alive": true})
	return [_x_at(interp, 130.0), _x_at(interp, 160.0), _x_at(interp, 198.0), _x_at(interp, 201.0)]


func _test_interpolator(native: bool) -> void:
	_section("gs-net's interpolator, %s: a jump over the teleport distance is cut" % ("native" if native else "GDScript tracks"))
	var off := _interp(0.0, native)
	if native and not off.is_native():
		print("  (no native library: GDScript tracks only)")
	var glide := _glide(off)
	_check(glide[0] < DEATH.x and glide[0] > SPAWN.x, "without the cut the body glides: a third into the gap it is between the two", "%s" % glide[0])
	var cut := _interp(30.0, native)
	var seen := _glide(cut)
	_check(is_equal_approx(seen[0], DEATH.x), "with the cut, a third into the gap it is still at the death spot", "%s" % seen[0])
	_check(is_equal_approx(seen[1], DEATH.x), "two thirds in, still there", "%s" % seen[1])
	_check(is_equal_approx(seen[2], DEATH.x) or seen[2] < DEATH.x and seen[2] > SPAWN.x, "the last ticks blend over one tick only", "%s" % seen[2])
	_check(is_equal_approx(seen[3], SPAWN.x), "and after the respawn tick it is at the spawn", "%s" % seen[3])
	var walk := _interp(30.0, native)
	walk.push(7, 100, {&"net_position": Vector3(0, 1, 0)})
	walk.push(7, 110, {&"net_position": Vector3(10, 1, 0)})
	_check(absf(_x_at(walk, 105.0) - 5.0) < 0.01, "a walk under the distance is still interpolated", "%s" % _x_at(walk, 105.0))
	_done()


func _remote() -> FcPlayer:
	var p := FcPlayer.new()
	_root.add_child(p)
	p.health = GSHealth.new()
	p.add_child(p.health)
	p.body_mesh = MeshInstance3D.new()
	p.add_child(p.body_mesh)
	p.held = Node3D.new()
	p.add_child(p.held)
	return p


func _test_hold() -> void:
	_section("a remote body made alive again draws nothing until it is drawn at the spawn")
	var p := _remote()
	p.health.alive = true
	p.protected_view = true
	var drawn := GSFpsState.new()
	drawn.position = DEATH
	p.note_respawn(SPAWN)
	p.global_position = DEATH
	p._present_tail(0.016, drawn)
	_check(p.body_mesh.visible == false, "drawn at the death spot: the body is hidden")
	_check(p.held.visible == false, "and its gun")
	_check(p.protection_bubble == null or not p.protection_bubble.visible, "and no spawn bubble")
	_check(p.beacon_marker == null, "and no beacon")
	drawn.position = (DEATH + SPAWN) * 0.5
	p._present_tail(0.016, drawn)
	_check(p.body_mesh.visible == false and p.protection_bubble == null, "mid-glide: still nothing")
	drawn.position = SPAWN
	p._present_tail(0.016, drawn)
	_check(p.respawn_at.x == INF, "drawn at the spawn: the wait is over")
	_check(p.body_mesh.visible == true, "the body is mended and drawn there")
	_check(p.protection_bubble != null and p.protection_bubble.visible, "with its spawn bubble")
	p.body_mesh.visible = false
	p._present_tail(0.016, drawn)
	_check(not p.protection_bubble.visible, "a hidden body shows no spawn bubble")
	p.body_mesh.visible = true
	p._present_tail(0.016, drawn)
	_check(p.protection_bubble.visible, "and it comes back with the body")
	var off := p.protection_bubble.global_position - p.global_position
	p.global_position += Vector3(5.0, 0.0, 0.0)
	_check((p.protection_bubble.global_position - p.global_position).is_equal_approx(off), "the bubble follows a body that is not presented")
	p.protected_view = false
	_check(not p.protection_bubble.visible, "and goes when protection ends, presented or not")
	_done()

	_section("a wait that never ends does not hide a body for good")
	var q := _remote()
	q.health.alive = true
	q.note_respawn(SPAWN)
	q.set("_respawn_since_ms", Time.get_ticks_msec() - FcPlayer.RESPAWN_WAIT_MS - 1)
	drawn.position = DEATH
	q._present_tail(0.016, drawn)
	_check(q.respawn_at.x == INF, "after the wait the body is drawn wherever it is")
	_check(q.body_mesh.visible == true, "and visible")
	_done()

	_section("a respawn next to the death spot is not delayed")
	var r := _remote()
	r.health.alive = true
	r.note_respawn(DEATH + Vector3(0.5, 0, 0))
	r._present_tail(0.016, drawn)
	_check(r.body_mesh.visible == true and r.respawn_at.x == INF, "drawn at once")
	_done()


func _run() -> void:
	_root = Node3D.new()
	add_child(_root)
	await get_tree().process_frame
	_test_interpolator(false)
	_test_interpolator(true)
	_test_hold()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)
