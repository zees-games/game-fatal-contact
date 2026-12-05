extends SceneTree
## In-process microbench of GSHitchLog's per-frame cost: `godot --headless --path . -s res://tools/hitch_cost_bench.gd`.
func _init() -> void:
	var h := GSHitchLog.new()
	h.keep = 64
	var sink := [0]
	h.frame_measured.connect(func(rec: Dictionary) -> void: sink[0] += int(rec["ms"]))
	h.threshold_ms = 33.0
	GSFrameCost.enabled = true
	h.start(self)
	for i in 200:
		h._on_process()
	var n := 5000
	var t0 := Time.get_ticks_usec()
	for i in n:
		h._on_process()
	var per := float(Time.get_ticks_usec() - t0) / n
	var t1 := Time.get_ticks_usec()
	for i in n:
		var _r := h._read()
	var rd := float(Time.get_ticks_usec() - t1) / n
	print("HITCH_COST on_process_us=%.2f read_us=%.2f" % [per, rd])
	h.stop()
	quit()
