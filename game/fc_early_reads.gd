extends RefCounted

## The boot's resource reads asked of the loader threads as soon as the client knows it needs them, and taken where they
## are used, through gs-core's GSThreadedReads (gs-core 58 and up). The map's surface photographs and bake were read on
## threads only once the level build started (FcMap.to_scene_async), behind the map io and the shader warm; asked at setup,
## they are read by then. Off ([member enabled] false, an older core, or no usable loader threads) every caller keeps its own
## path: the map its in-frame threaded reads, as before.

## The core level GSThreadedReads arrived in.
const READS_LEVEL := 58
const READS_SCRIPT := "res://addons/gs_core/loading/gs_threaded_reads.gd"
const FcFrameProbe := preload("fc_frame_probe.gd")

## cl_threaded_reads: 1 asks the boot's reads early through GSThreadedReads; 0 keeps each caller's own reads. Read at
## launch from `--cl_threaded_reads 0` or the page's `?cl_threaded_reads=0`, and a console cvar for later map loads.
static var enabled: bool = FcFrameProbe.launch_value("cl_threaded_reads") != "0":
	set(value):
		enabled = value
		if not value:
			drop()

## The shared GSThreadedReads (a RefCounted), made on first use.
static var _reads: RefCounted = null


## Whether early reads are on: the cvar, a core with GSThreadedReads, and loader threads that run beside the frame.
static func active() -> bool:
	return enabled and GSAddonApi.build_level("gs_core") >= READS_LEVEL and FcFrameProbe.loader_threads_usable()


## Starts reading [param paths] (missing, cached and already asked ones are skipped). Returns how many started; 0 while off.
static func request(paths: PackedStringArray, type_hint: String = "") -> int:
	if not active():
		return 0
	if _reads == null:
		var script := load(READS_SCRIPT) as Script
		if script == null:
			return 0
		_reads = script.new() as RefCounted
	return int(_reads.call(&"request", paths, type_hint))


## Whether [param path] was asked early and not taken yet.
static func asked(path: String) -> bool:
	return _reads != null and bool(_reads.call(&"asked", path))


## Whether [param path] was asked and its read is still running: the caller waits a frame and asks again.
static func reading(path: String) -> bool:
	return _reads != null and bool(_reads.call(&"reading", path))


## The resource read for [param path] (blocking if still [method reading]); null when it was not asked.
static func take(path: String) -> Resource:
	if not asked(path):
		return null
	return _reads.call(&"take", path) as Resource


## Ends every read not taken yet.
static func drop() -> void:
	if _reads != null:
		_reads.call(&"drop")
