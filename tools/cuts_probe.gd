## The render cuts' bench side (game/fc_render_cuts.gd), split out of perf_bench.gd.
extends RefCounted


## `--cut-gun-range M`, `--cut-small-shadow M`, `--cut-idle-quads 1` (game/fc_render_cuts.gd): the cuts are swept over the tree at the start of
## the recorded window and every `--cuts-sweep S` seconds (default 1; nodes spawned later). `--cuts-parity 1` (with `--pilot-view fixed`):
## time frozen, six stops, each shot cuts off then cuts on (the nodes put back), PNGs under `--cuts-dir`, a CUTS_PARITY line per stop.
static func start(host: Node, args: Dictionary, fixed: Node) -> void:
	var cuts := preload("../game/fc_render_cuts.gd")
	if int(args.get("cuts-parity", 0)) != 0:
		await _parity(host, args, fixed)
		return
	if not cuts.active():
		return
	host.call(&"say", "cuts sweep %s" % JSON.stringify(cuts.apply(host.get_tree().root)))
	var timer := Timer.new()
	timer.wait_time = float(args.get("cuts-sweep", 1.0))
	timer.timeout.connect(func() -> void: var _r := cuts.apply(host.get_tree().root))
	host.add_child(timer)
	timer.start()


static func _parity(host: Node, args: Dictionary, fixed: Node) -> void:
	var cuts := preload("../game/fc_render_cuts.gd")
	var dir := String(args.get("cuts-dir", "user://cuts_parity"))
	DirAccess.make_dir_recursive_absolute(dir)
	var stops := 6
	var was_scale := Engine.time_scale
	Engine.time_scale = 0.0
	for i in range(stops):
		if fixed != null:
			fixed.set("_t", (float(i) + 0.3) * float(fixed.get("cycle")) / float(stops))
		for _f in 4:
			await host.get_tree().process_frame
		var on_g := cuts.gun_range
		var on_s := cuts.small_shadow
		var on_q := cuts.idle_quads
		cuts.gun_range = 0.0
		cuts.small_shadow = 0.0
		cuts.idle_quads = false
		var _r0 := cuts.apply(host.get_tree().root)
		for _f in 3:
			await host.get_tree().process_frame
		var a := host.get_viewport().get_texture().get_image()
		cuts.gun_range = on_g
		cuts.small_shadow = on_s
		cuts.idle_quads = on_q
		var counts := cuts.apply(host.get_tree().root)
		for _f in 3:
			await host.get_tree().process_frame
		var b := host.get_viewport().get_texture().get_image()
		cuts.revert()
		var differing := 0
		var worst := 0.0
		if a.get_size() == b.get_size():
			for y in range(0, a.get_height()):
				for x in range(0, a.get_width()):
					var ca := a.get_pixel(x, y)
					var cb := b.get_pixel(x, y)
					var d := maxf(absf(ca.r - cb.r), maxf(absf(ca.g - cb.g), absf(ca.b - cb.b)))
					if d > 2.0 / 255.0:
						differing += 1
					worst = maxf(worst, d)
		var _s0 := a.save_png("%s/stop%d_off.png" % [dir, i])
		var _s1 := b.save_png("%s/stop%d_on.png" % [dir, i])
		host.call(&"say", "CUTS_PARITY stop %d size %s differing_px %d of %d worst %.3f cuts %s" % [i, a.get_size(), differing, a.get_width() * a.get_height(), worst, JSON.stringify(counts)])
	Engine.time_scale = was_scale


