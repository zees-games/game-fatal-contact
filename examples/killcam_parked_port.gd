extends RefCounted
## headless_killcam's check that a parked view model gives its render target back.

const KillPovView := preload("../game/fc_kill_pov_view.gd")


## fc-memory-growth-1: a rig parked after its wall-free pass ran kept a screen-size render target for the rest of the match.
static func run(suite: Node, check: Callable, view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> void:
	view.present.call({"camera": cam, "aux": aux, "fov": 75.0, "behind": false})
	var rig: AwViewModel = view.hands
	if rig == null or rig._overlay == null:
		check.call(false, "the kill view's gun has a wall-free pass for the parked port check")
		view.present.call({})
		return
	var was_current := cam.current
	cam.current = true
	rig._overlay.update(true, cam)
	var port: SubViewport = rig._overlay._viewport
	var full := port.size
	# A hitch in the frame that parks it: the next delta counts this time too, so a timer on deltas rings before the wall clock is there.
	OS.delay_msec(700)
	view.present.call({})
	var kept := port.size
	await suite.get_tree().process_frame
	await suite.get_tree().process_frame
	var held_mb := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	var give_up := Time.get_ticks_msec() + int((AwViewOverlay.release_idle_sec + 5.0) * 1000.0)
	while port.size.x > 2 and Time.get_ticks_msec() < give_up:
		await suite.get_tree().process_frame
	await suite.get_tree().process_frame
	await suite.get_tree().process_frame
	# 0 headless; on a GPU box this is what the parked port cost.
	print("parked port: texture memory %.0f MB at park, %.0f MB after the idle time (%s)" % [held_mb, Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, full])
	cam.current = was_current
	check.call(full.x > 2 and kept == full and port.size.x <= 2, "a parked view model's wall-free pass gives its render target back after the idle time",
		"full %s, at park %s, after %s" % [full, kept, port.size])
