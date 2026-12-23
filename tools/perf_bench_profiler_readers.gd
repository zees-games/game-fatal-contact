extends RefCounted

## perf_bench.gd's two readers from gs-profiler, by path: v0.1.9 lacks both classes, and naming one there breaks the whole bench.
## Each says so when its flag asks for a missing one.


## `--obj-soak SEC`: the object soak node, or null when the flag is off.
static func object_soak(bench: Node, every: float, say: Callable) -> Node:
	if every <= 0.0: return null
	var script := _script("runtime/gs_profiler_object_soak.gd", "obj-soak", say)
	return script.call(&"attach", bench, every) if script != null else null


## `--tex-census N`: the texture memory report.
static func texture_census(top: int, root: Node, say: Callable) -> void:
	if top <= 0: return
	var script := _script("core/gs_profiler_texture_census.gd", "tex-census", say)
	if script != null: script.call(&"report", top, root, say)


static func _script(file: String, flag: String, say: Callable) -> Script:
	var path := "res://addons/gs_profiler/" + file
	if ResourceLoader.exists(path): return load(path) as Script
	say.call("--%s ignored: this gs-profiler has no %s" % [flag, file])
	return null
