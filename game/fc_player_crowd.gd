@tool
## The crowd's calls beside the thinning (fc_player_state.gd): which bodies follow their side's body, and who writes the drawn feet.
extends "fc_nameplate_view.gd"

## `cl_remote_follow_native`: with [member present_native], gs-sim picks the bodies whose side look changed (`GSSimPresentLod.follow_changes`) and
## only those get [method FcPlayer.follow_team_body]; 0 asks every body in script. Off by default: measured on 32 bodies (release build) the script
## loop costs 2 us and this 6 us, the native reads of two script members per body costing more than the script calls they save.
static var follow_native: bool = false

## `cl_drawn_feet_native`: gs-sim writes the lag pass's drawn feet ([method FcNetBridge.draw_frame]); false loops in script.
## Off by default: measured on 32 bodies (release build) the script loop costs 12 us and write_feet 22 us (four native
## reads of script members per body).
static var feet_native: bool = false

## Lets every one of [param bodies] follow its side's body ([method follow_team_body]). Natively only the bodies whose
## (team, [member FcTeamBodies.version]) differs from the one they were judged for are called, which is all the script
## test lets through; the dead and meshless ones it lets through are still declined by `follow_team_body` itself.
static func follow_team_bodies(bodies: Array) -> void:  # perf-lint: allow untyped_array follow_changes takes the plain VarArray FcClient already holds
	if follow_native and _crowd_lod != null and _crowd_lod.has_method(&"follow_changes"):  # perf-lint: allow dynamic_call once per frame
		for i: int in _crowd_lod.follow_changes(bodies, FcTeamBodies.version):
			bodies[i].follow_team_body()
		return
	for body in bodies:
		body.follow_team_body()
