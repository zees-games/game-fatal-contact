extends "../examples/headless_killview_bodies.gd"

## Frames of the kill view check's bodies from a camera beside them (a GPU box, never llvmpipe): the replayed victim, then live bots in turn.
## Run: godot --path . --resolution 960x540 res://tools/render_killview_bodies.tscn -- <outdir>. Each frame prints a BODY line with what the check measured.

const EVERY := 3
const PER_CLIP := 24
const LIVE_CLIPS := 5
const SIDE := 2.6

var _out := "res://screenshots/killview_bodies"
var _view: SubViewport = null
var _cam: Camera3D = null
var _frames := {}
var _due := ""
var _live_on: Node = null
var _live_clip := 0
var _step := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		_out = args[0]
	var _made := DirAccess.make_dir_recursive_absolute(_out)
	_view = SubViewport.new()
	_view.size = Vector2i(640, 640)
	_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_view.world_3d = get_viewport().find_world_3d()
	add_child(_view)
	_cam = Camera3D.new()
	_cam.fov = 45.0
	_view.add_child(_cam)
	_cam.make_current()
	super()


func _process(delta: float) -> void:
	if _due != "":
		_frames[_due] = _view.get_texture().get_image()
		_due = ""
	_step += 1
	if not _watching:
		GSHumanoidFrames.watchers.erase(_cam)
	super(delta)


func _drawn(who: String, p: Node, what: Dictionary) -> void:
	# The first replay films the victim, the second his killer; the camera counts as a viewer only then, so it never changes a recording.
	if who != "live" and (p == _killer) != (_kills == 1):
		return
	if who == "bot" and p != _killer:
		return
	if _watching and not _cam in GSHumanoidFrames.watchers:
		GSHumanoidFrames.watchers.append(_cam)
	if who == "live":
		if _live_clip >= LIVE_CLIPS:
			return
		if _live_on == null and float(what["speed"]) > RUN_SPEED:
			_live_on = p
		if p != _live_on:
			return
	var body: Node3D = p.get(&"body_mesh")
	var mid := body.global_position + Vector3.UP * 0.8
	_cam.look_at_from_position(mid + body.global_basis.orthonormalized() * Vector3(SIDE, 0.5, -SIDE * 0.5), mid)
	if _step % EVERY != 0 or _due != "":
		return
	var clip := who if who != "live" else "live%d" % _live_clip
	var k := 0
	while _frames.has("%s_%03d" % [clip, k]):
		k += 1
	if who == "live" and k >= PER_CLIP:
		_live_on = null
		_live_clip += 1
		return
	if k >= PER_CLIP * 4:
		return
	_due = "%s_%03d" % [clip, k]
	print("BODY ", _due, " ", JSON.stringify(what))


func _report(expected: int = 0) -> void:
	for name: String in _frames:
		var _saved := (_frames[name] as Image).save_png("%s/%s.png" % [_out, name])
	print("saved %d frames in %s" % [_frames.size(), _out])
	super(expected)
