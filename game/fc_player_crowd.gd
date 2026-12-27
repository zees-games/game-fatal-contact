@tool
## The crowd's calls beside the thinning (fc_player_state.gd): which bodies follow their side's body, and who writes the drawn feet.
extends "fc_nameplate_view.gd"

## `cl_remote_follow_events`: the pass runs only after a side, a body or [member FcTeamBodies.version] changed ([member follow_dirty]),
## so a frame where nothing did loops over nobody; false asks every body every frame.
static var follow_events: bool = true
## The body count and [member FcTeamBodies.version] the last settled pass saw.
static var _follow_seen := Vector2i(-1, -1)

## `cl_remote_follow_native`: a pass that does run is judged by gs-sim (`GSSimPresentLod.follow_changes`, with [member present_native]).
## Off by default: on 32 bodies (release build) the script loop costs 2 us and this 6 us, two script members read back per body.
static var follow_native: bool = false

## Lets every one of [param bodies] follow its side's body ([method follow_team_body]). Natively only the bodies whose
## (team, [member FcTeamBodies.version]) differs from the one they were judged for are called, which is all the script
## test lets through; the dead and meshless ones it lets through are still declined by `follow_team_body` itself.
static func follow_team_bodies(bodies: Array) -> void:  # perf-lint: allow untyped_array follow_changes takes the plain VarArray FcClient already holds
	var seen := Vector2i(bodies.size(), FcTeamBodies.version)
	if follow_events and not follow_dirty and seen == _follow_seen:
		return
	if follow_native and _crowd_lod != null and _crowd_lod.has_method(&"follow_changes"):  # perf-lint: allow dynamic_call only on a frame something changed
		for i: int in _crowd_lod.follow_changes(bodies, FcTeamBodies.version):
			bodies[i].follow_team_body()
	else:
		for body in bodies:
			body.follow_team_body()
	if not follow_events:
		return
	# A dead body declines until its next life, so the pass stays due while one is left unjudged. A meshless one is due again when built.
	var left := false
	for body in bodies:
		if body.body_mesh != null and body._team_judged != Vector2i(body.team, FcTeamBodies.version):
			left = true
			break
	follow_dirty = left
	_follow_seen = seen
