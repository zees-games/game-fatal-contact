extends SceneTree
## What a SubViewport really costs on the GPU, beside the size x 8 x MSAA estimate tools/soak_sampler.gd prints as SubViewportMB. Needs a real
## renderer (tools/viewport_mem.sh, on a GPU box). Each case builds one 3D viewport, renders a few frames, and prints the growth of
## RENDER_TEXTURE_MEM_USED / RENDER_BUFFER_MEM_USED in MB, then the same after the viewport shrinks to 1x1 and after it is freed.

const MB := 1048576.0


func _initialize() -> void:
	var size := Vector2i(1920, 1080)
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2:
		size = Vector2i(int(args[0]), int(args[1]))
	_run.call_deferred(size)


func _tex() -> float:
	return Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / MB


func _buf() -> float:
	return Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / MB


func _frames(n: int) -> void:
	for i in n:
		await process_frame
	await RenderingServer.frame_post_draw


func _run(size: Vector2i) -> void:
	await _frames(5)
	print("VPMEM size=%s method=%s base tex=%.1f buf=%.1f" % [size, RenderingServer.get_current_rendering_method(), _tex(), _buf()])
	var cases := [
		["plain msaa0", Viewport.MSAA_DISABLED, false, false],
		["plain msaa4x", Viewport.MSAA_4X, false, false],
		["plain msaa8x", Viewport.MSAA_8X, false, false],
		["transparent msaa0", Viewport.MSAA_DISABLED, true, false],
		["transparent msaa2x", Viewport.MSAA_2X, true, false],
		["transparent msaa4x", Viewport.MSAA_4X, true, false],
		["transparent msaa8x", Viewport.MSAA_8X, true, false],
		["transparent msaa4x +env(glow,ssao,ssr)", Viewport.MSAA_4X, true, true],
		["transparent msaa0 +env(glow,ssao,ssr)", Viewport.MSAA_DISABLED, true, true],
	]
	for c: Array in cases:
		await _case(String(c[0]), size, int(c[1]), bool(c[2]), bool(c[3]))
	quit(0)


func _case(label: String, size: Vector2i, msaa: int, transparent: bool, env: bool) -> void:
	var t0 := _tex()
	var b0 := _buf()
	var view := SubViewport.new()
	view.size = size
	view.msaa_3d = msaa as Viewport.MSAA
	view.transparent_bg = transparent
	var cam := Camera3D.new()
	view.add_child(cam)
	if env:
		var e := Environment.new()
		e.glow_enabled = true
		e.ssao_enabled = true
		e.ssr_enabled = true
		cam.environment = e
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	mesh.position = Vector3(0, 0, -3)
	view.add_child(mesh)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	await _frames(4)
	var t1 := _tex()
	var b1 := _buf()
	var samples: int = [1, 2, 4, 8][clampi(msaa, 0, 3)]
	var estimate: float = float(size.x * size.y) * 8.0 * float(samples) / MB
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.size = Vector2i(1, 1)
	await _frames(4)
	var t2 := _tex()
	view.queue_free()
	await _frames(4)
	var t3 := _tex()
	print("VPMEM %-42s tex +%.1f buf +%.1f (estimate %.1f) | at 1x1 tex %+.1f | freed tex %+.1f buf %+.1f" % [
		label, t1 - t0, b1 - b0, estimate, t2 - t0, t3 - t0, _buf() - b0])

