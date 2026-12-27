extends "fc_kill_pov_arms.gd"

## What gs-sim's frame of the kill view (`GSSimFcKillScreen`) reads off it: the replay lens held out of walls and kicked
## with the killer's recoil, split out of fc_kill_pov_view.gd (file size gate).

const KillPov := preload("fc_kill_pov.gd")
const FcKillPovRecoil := preload("fc_kill_pov_recoil.gd")

## Layers the replay lens must stay out of (world and props); 0 skips the clearance.
var world_mask := 0
## The killer's view model; the lens takes its aim zoom.
var hands: AwViewModel = null
## The killer's recoil, shot by shot, on the replay camera.
var recoil := FcKillPovRecoil.new()
## gs-sim's frame of the killer's screen, made on first use.
var _screen: RefCounted = null


## [member _screen]; null without the library, and the kill view then shows no hands.
# hot-script: hook made once a view, then a compare.
func _native_screen() -> RefCounted:
	if _screen == null and FcViewArms.bind_native() and ClassDB.class_exists(&"GSSimFcKillScreen"):
		_screen = ClassDB.instantiate(&"GSSimFcKillScreen")
		_screen.setup(FcViewArms.GloveCuff, FcViewArms._follower)
	return _screen
