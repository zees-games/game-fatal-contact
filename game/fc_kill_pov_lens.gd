extends "fc_kill_pov_arms.gd"

## The kill view's replay lens, split out of fc_kill_pov_view.gd (file size gate): held out of walls and kicked with
## the killer's recoil, by gs-sim's `GSSimKillLens` where the library has it.

const KillPov := preload("fc_kill_pov.gd")
const FcKillPovRecoil := preload("fc_kill_pov_recoil.gd")
const FcPlayer := preload("fc_player.gd")
const FcAttach := preload("fc_attach.gd")
## Metres per second the lens may slide out of a wall.
const EASE_SPEED := 6.0

## Layers the replay lens must stay out of (world and props); 0 skips the clearance.
var world_mask := 0
## The killer's view model; [method _kick] reads its aim zoom.
var hands: AwViewModel = null
var _push := Vector3.ZERO
## Whether gs-sim's `GSSimKillLens` may hold the lens off walls and kick it; off, the script does.
static var native: bool = true
static var _lens_has: int = -1
var _lens: RefCounted = null
## The killer's recoil, shot by shot, on the replay camera.
var recoil := FcKillPovRecoil.new()
## Returns [key, look] of the killer now playing; unset draws a stock person.
var killer_look_fn: Callable = Callable()
## The replay camera's physics space ([method _clear_lens]).
var _space_cam: Camera3D = null
var _space: PhysicsDirectSpaceState3D = null


## gs-sim's lens, made on first use; null when it is off or the library lacks it.
# hot-script: probed once a process, then a compare.
func _native_lens() -> RefCounted:
	if _lens_has < 0:
		_lens_has = int(GSSim.has(&"kill_lens"))
	if _lens == null and _lens_has == 1:
		_lens = ClassDB.instantiate(&"GSSimKillLens")
	return _lens if native else null


## The next kill view starts from its own eye.
# hot-script: once, when a kill view ends.
func _rest_lens() -> void:
	_push = Vector3.ZERO
	if _lens != null:
		_lens.reset()


## Pulls the lens out of any solid the recorded eye stood in or against; the move eases so a cut never snaps.
func _clear_lens(cam: Camera3D) -> void:
	if world_mask == 0 or not cam.is_inside_tree():
		return
	# The space is looked up once per replay camera, not a frame.
	if cam != _space_cam or _space == null:
		_space_cam = cam
		_space = cam.get_world_3d().direct_space_state  # perf-lint: allow singleton_lookup once per replay camera
	var lens := _native_lens()
	if lens != null:
		# Inside a wall even from behind the eye: the way out is looked for here, which is rare.
		if not lens.clear(cam, world_mask, get_process_delta_time()):
			lens.settle(cam, KillPov.clear_eye(_space, cam.global_position, -cam.global_basis.z, world_mask), get_process_delta_time())
		return
	var want := KillPov.clear_eye(_space, cam.global_position, -cam.global_basis.z, world_mask)
	var step := want - cam.global_position
	# Out of a solid at once, back toward the recorded eye gradually.
	_push = step if step.length() >= _push.length() else _push.move_toward(step, EASE_SPEED * get_process_delta_time())
	cam.global_position += _push


## The killer's recoil and aim on the replay camera, as [code]FcPlayer.present[/code] puts them on a live one;
## the host or client places the camera afresh each frame, so nothing accumulates.
func _kick(cam: Camera3D) -> void:
	var lens := _native_lens()
	if lens != null:
		lens.kick(cam, recoil.step(get_process_delta_time()), hands.aim_fov_scale())
	else:
		_kick_script(cam)


# hot-script: the fallback of the native kick.
func _kick_script(cam: Camera3D) -> void:
	var punch := recoil.step(get_process_delta_time())
	if punch.is_finite():
		cam.rotate_object_local(Vector3.RIGHT, deg_to_rad(punch.x))
		cam.global_rotate(Vector3.UP, deg_to_rad(punch.y))
	cam.fov *= hands.aim_fov_scale()


# hot-script: hook wired once, when the kill view is mounted.
## The killer of [param target]'s kill: their arms' look, and their gun's fittings each time the replay shows another gun.
func _wire_killer(game: Object, target: Object) -> void:
	killer_look_fn = func() -> Array: return look_for(game, killer_of(target))
	recoil.on_weapon = func(id: StringName) -> void: _dress_killer_gun(killer_of(target), id)


# hot-script: hook once per weapon change in a replay.
## The optic and the rest of what the killer's [param id] wears, on the replayed view model: without it the replay aims
## down a bare gun where the killer saw a scope.
func _dress_killer_gun(killer: int, id: StringName) -> void:
	if hands == null or killer == 0 or rules == null or not rules.has_method(&"player_for"):
		return
	var p := rules.call(&"player_for", killer) as FcPlayer
	if p == null:
		return
	var fitting: GSWeaponFitting = null
	var arsenal := p.arsenal
	if p.mirrored:
		var catalogue := FcPlayer.weapon_catalogue()
		var def: GSWeaponDef = catalogue.get_def(id) if catalogue.has(id) else null
		if p.mirror_weapon == id and def != null and FcAttach.catalogue().code_bits(def) <= GSWeaponNetSync.FITTED_BITS:
			fitting = FcAttach.catalogue().decode(def, p.mirror_fitted)
	elif arsenal != null and arsenal.current() != null and arsenal.current().id() == id:
		fitting = arsenal.fitting_at(arsenal.current_slot())
	hands.set_fitting(fitting)
