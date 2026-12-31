extends RefCounted

## headless_killcam's check of the killcam's native rows (FcKillcamNative) against FcKillcamBodies.state_of, for the
## players of a live match as they stand, then drawn from every kind of alpha, crouched, aiming and mirrored.

const Bodies := preload("../game/fc_killcam_bodies.gd")
const Native := preload("../game/fc_killcam_native.gd")
const KillPov := preload("../game/fc_kill_pov.gd")

const CHECKS := 4
const ALPHAS: Array[float] = [0.0, 0.37, 1.0, 1.6, 2.5, -0.4, -1.5, NAN]


static func check(suite: GSGameCheckSuite, players: Array) -> void:
	if not Native.available():
		for i in CHECKS:
			suite._check(true, "no native killcam rows in this install: the script records every body")
		return
	for p: Object in players:
		var _made := Bodies.state_of(p as Node)  # the script makes the marks on its first ask
	var wrong: Array[String] = []
	var taken := _compare(players, wrong, "as drawn")
	suite._check(taken > 0 and wrong.is_empty(), "the killcam's native rows are the script's", "%d of %d taken, %s, left for %s" % [taken, players.size(), wrong, Native.refusals()])
	wrong.clear()
	taken = 0
	var clocked := 0  # bodies drawn by their controller's clock that the kernel took
	for p: Object in players:
		var was: Array = [p.drawn_alpha, p.interpolate_body, p.aim_held, p.mirrored, p._position_two_back, p.controller.state.crouch_fraction, p.controller.state.velocity]
		p.interpolate_body = true
		p.controller.state.velocity = Vector3(3.3, -1.0, 4.7)
		for alpha in ALPHAS:
			p.drawn_alpha = alpha
			p.aim_held = not p.aim_held
			p._position_two_back = p.global_position + Vector3(0.7, 0.1, -0.3)
			p.controller.state.crouch_fraction = 0.61 if p.aim_held else 0.0
			var took := _compare([p], wrong, "alpha %s" % alpha)
			taken += took
			clocked += took if is_nan(alpha) else 0
		p.mirrored = not p.mirrored
		taken += _compare([p], wrong, "mirrored the other way")
		p.drawn_alpha = was[0]
		p.interpolate_body = was[1]
		p.aim_held = was[2]
		p.mirrored = was[3]
		p._position_two_back = was[4]
		p.controller.state.crouch_fraction = was[5]
		p.controller.state.velocity = was[6]
	suite._check(taken > 0 and wrong.is_empty(), "and drawn ahead, behind, crouched, aiming or mirrored", "%d taken, %s" % [taken, wrong.slice(0, 4)])
	suite._check(clocked == players.size() or not Native.tells_refusals(), "a body drawn by its controller's clock is not left for the script", "%d of %d taken, left for %s" % [clocked, players.size(), Native.refusals()])
	Native.enabled = false
	var left := Native.record(players, _places(players), {})
	Native.enabled = true
	suite._check(left.size() == players.size(), "cl_killcam_native 0 leaves every body to the script", str(left.size()))


static func _places(players: Array) -> Array:
	var ids: Array = []
	ids.resize(players.size())
	return ids


## How many of [param players] the kernel took; a row unlike the script's is told in [param wrong].
static func _compare(players: Array, wrong: Array[String], what: String) -> int:
	var ids := _places(players)
	var shot := {}
	var left := Native.record(players, ids, shot)
	for i in players.size():
		if left.has(i):
			continue
		var p: Object = players[i]
		var row: Array = Bodies.state_of(p as Node)
		row = row.slice(0, row.size() - KillPov.SIZE)
		KillPov.fill_aux(p)  # state_of's aux is the tick's first reading
		row.append_array(Array(KillPov.aux_buf))
		if ids[i] != p.player_id or not shot.has(ids[i]) or shot[ids[i]] != row:
			wrong.append("%s: %s, not %s" % [what, shot.get(ids[i]), row])
	return players.size() - left.size()
