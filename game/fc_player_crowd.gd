@tool
## The crowd's calls beside the thinning (fc_player_state.gd): which bodies follow their side's body, and who writes the drawn feet.
extends "fc_nameplate_view.gd"

const FcSideLoops := preload("fc_side_loops.gd")

## `cl_remote_follow_events`: the pass runs only after a side, a body or [member FcTeamBodies.version] changed ([member follow_dirty]),
## so a frame where nothing did loops over nobody; false asks every body every frame.
static var follow_events: bool = true
## The body count and [member FcTeamBodies.version] the last settled pass saw.
static var _follow_seen := Vector2i(-1, -1)

## Lets every one of [param bodies] whose side or team bodies changed follow its side's body ([method follow_team_body]).
static func follow_team_bodies(bodies: Array) -> void:  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
	var seen := Vector2i(bodies.size(), FcTeamBodies.version)
	if follow_events and not follow_dirty and seen == _follow_seen:
		return
	if _team_follow == null:
		_team_follow = FcSideLoops.make_native(&"GSSimFcTeamFollow", &"follow")
		if _team_follow == null:
			return
	var left: bool = _team_follow.follow(bodies, FcTeamBodies.version)
	if follow_events:
		follow_dirty = left
		_follow_seen = seen
