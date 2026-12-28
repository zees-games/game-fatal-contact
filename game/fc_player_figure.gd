@tool
extends "fc_player_build.gd"

const FcNewerApi := preload("fc_newer_api.gd")
## gs-player-char's first level with `GSHumanoidFigureBatch`.
const FIGURE_BATCH_LEVEL := 50
## gs-player-char's first level with `GSHumanoidFigure.resume`.
const FIGURE_RESUME_LEVEL := 97
## How far above its origin a drawn body looks for the floor to stand on, metres ([member GSHumanoidFigure.floor_reach]).
const FIGURE_FLOOR_REACH := 0.6  # under the 0.69 m crouched hull: nothing it stands under is in reach
## GSHumanoidFigure.Hold, and the carry script: named by path so a server does not compile the figure's closure.
const HOLD_NONE := 0
const HOLD_GUN := 1
const HOLD_MELEE := 2
const CARRY_SCRIPT := "res://addons/gs_player_char/nodes/gs_humanoid_carry.gd"
const HoldTuning := preload("fc_hold_tuning.gd")
## The carry classes [method _carry_styles] raises to a high ready.
const LONG_GUNS: Array[StringName] = [&"rifle", &"smg", &"shotgun", &"sniper"]

## `cl_figure_batch`: 1 steps every body's figure of a frame in one `GSHumanoidFigureBatch.animate_all` (one native restore,
## upper and lower call for them all) between [method open_figure_batch] and [method close_figure_batch]; 0, or a
## gs-player-char before [constant FIGURE_BATCH_LEVEL], steps each figure where its body presents. The same poses either way.
static var figure_batch := true
static var _batch_script: Script = null
static var _batch_open := false
static var _batch_figures: Array = []
static var _batch_speeds := PackedFloat64Array()
static var _batch_deltas := PackedFloat64Array()


## Starts queueing the figure steps of this frame's presents (with [member figure_batch] and a gs-player-char that has it).
static func open_figure_batch() -> void:
	if figure_batch and _batch_script == null and GSAddonApi.build_level("gs_player_char") >= FIGURE_BATCH_LEVEL:
		_batch_script = FcNewerApi.script_of(&"GSHumanoidFigureBatch")
	_batch_open = figure_batch and _batch_script != null


## `cl_figure_budget_us`: microseconds a frame spends stepping figures in [method close_figure_batch]; the figures left carry to
## the next frame, each stepping once more with its own delta (a figure queued twice steps twice, so the time is never lost).
## 0 steps all of them at once. Default 1000: at 63 bots it cut p95 from about 20.9 to 19.5 ms.
static var figure_budget_usec := 1000
## `cl_figure_max_wait`: consecutive frames a carry may last before the whole queue is stepped anyway; 0 = no limit.
static var figure_max_wait := 4
## The fewest figures stepped per native call while a budget is set (the budget is checked between calls).
const FIGURE_CHUNK := 8
## Microseconds one figure's step has cost lately, and how much of that each call's own measure replaces.
static var _figure_usec := 60.0
const FIGURE_COST_EASE := 0.25
static var _carry_frames := 0


## Steps every figure queued since [method open_figure_batch] in one batch, each with its own speed and delta.
## With [member figure_budget_usec] it runs in chunks until the budget is spent and the rest carry to the next frame.
static func close_figure_batch() -> void:
	if not _batch_open:
		return
	_batch_open = false
	_drop_freed_figures()
	var count := _batch_figures.size()
	if count == 0:
		_carry_frames = 0
		return
	# One animate_all over everything: no budget, or a carry that has already lasted figure_max_wait frames.
	var unlimited := figure_budget_usec <= 0 or (figure_max_wait > 0 and _carry_frames >= figure_max_wait)
	# The first call takes as many as the last frames' cost per figure says the budget holds: each call restores, poses
	# and closes its own native batch, so one call for a crowd is cheaper than one per FIGURE_CHUNK.
	var step := count if unlimited else maxi(FIGURE_CHUNK, int(float(figure_budget_usec) / maxf(_figure_usec, 1.0)))
	var started := Time.get_ticks_usec()
	var done := 0
	while done < count:
		var stop := mini(done + step, count)
		var before := Time.get_ticks_usec()
		_batch_script.call(&"animate_all", _batch_figures.slice(done, stop), _batch_speeds.slice(done, stop), _batch_deltas.slice(done, stop))
		var now := Time.get_ticks_usec()
		_figure_usec = lerpf(_figure_usec, float(now - before) / float(stop - done), FIGURE_COST_EASE)
		done = stop
		step = count if unlimited else FIGURE_CHUNK
		if not unlimited and now - started >= figure_budget_usec:
			break
	if done == count:
		_batch_figures.clear()
		_batch_speeds.resize(0)
		_batch_deltas.resize(0)
		_carry_frames = 0
		return
	_batch_figures = _batch_figures.slice(done)
	_batch_speeds = _batch_speeds.slice(done)
	_batch_deltas = _batch_deltas.slice(done)
	_carry_frames += 1


## Takes out the figures freed since they were queued: a body rebuilt after its present queued the figure it had then.
static func _drop_freed_figures() -> void:
	for i in range(_batch_figures.size() - 1, -1, -1):
		if not is_instance_valid(_batch_figures[i]):
			_batch_figures.remove_at(i)
			_batch_speeds.remove_at(i)
			_batch_deltas.remove_at(i)


## Values per body of the native motion rows ([method _queue_anim]) and of their answers.
const ANIM_IN := 14
const ANIM_OUT := 7
## Values more in each with `GSSimRemoteRender.stride_anim`, which steps the stride ([method _stride_velocity]) as well.
const STRIDE_IN := 5
const STRIDE_OUT := 4
## True only while [method close_render_batch] runs the deferred anim pass: [method _animate_figure] then queues the body.
static var _anim_queueing := false
static var _q_anim: Array[Node3D] = []
static var _q_anim_drawn: Array[GSFpsState] = []
static var _q_anim_delta := PackedFloat64Array()
static var _q_anim_rows := PackedFloat64Array()
static var _q_anim_n := 0


## [method GSHumanoidFigure.animate] now, or queued for [method close_figure_batch] while a batch is open.
func _step_figure(speed: float, delta: float) -> void:
	if _figure_throws and _figure_hold_kind == HOLD_MELEE:
		figure.arms.fist = minf(figure.arms.fist, _figure_fist - delta / figure.arms.FIST_SECONDS)
	if not _batch_open:
		figure.animate(speed, delta)
		return
	_batch_figures.append(figure)
	_batch_speeds.append(speed)
	_batch_deltas.append(delta)

## True while the figure was skipped for a hidden body; the next frame shown resumes it fresh.
var _figure_frozen := false
## The addon level whose figure draws dash, launch and wall jump poses ([code]play_move[/code]).
const MOVE_POSE_LEVEL := 133
## The dash and launch cooldowns and wall jumps in air last drawn; a rise in one is that move. -1 until seen.
var _move_dash := -1.0
var _move_launch := -1.0
var _move_walls := 0
## Moves handed to the figure since it was built, for the real-server suite.
var move_poses_drawn: Dictionary[StringName, int] = {}


## A move shows in the replicated timers: its cooldown (or the wall jump count) goes up on the tick it happens.
func _figure_moves(drawn: GSFpsState) -> void:
	if _move_dash >= 0.0:
		if drawn.dash_cooldown_left > _move_dash + 0.2:
			_figure_move(&"dash")
		elif drawn.launch_cooldown_left > _move_launch + 0.2:
			_figure_move(&"launch")
		elif drawn.wall_jumps_in_air > _move_walls:
			_figure_move(&"wall_jump")
	_move_dash = drawn.dash_cooldown_left
	_move_launch = drawn.launch_cooldown_left
	_move_walls = drawn.wall_jumps_in_air


func _figure_move(named: StringName) -> void:
	if GSAddonApi.build_level("gs_player_char") >= MOVE_POSE_LEVEL and figure.call(&"play_move", named):  # perf-lint: allow dynamic_call older addon releases lack play_move; runs once per move
		move_poses_drawn[named] = move_poses_drawn.get(named, 0) + 1

## A vehicle seat's pose, or empty on foot. Written to the figure as well as the motion dictionary: the batched animation reads the figure's own flags.
# hot-script: one comparison a frame, writes animation flags only when the seat pose changes
func set_riding(pose: StringName) -> void:
	if pose == _riding:
		return
	_riding = pose
	# A driver is seated too: the figure draws the wheel pose only for a seated, driving body.
	_figure_motion["seated"] = pose == &"sit" or pose == &"drive"
	_figure_motion["driving"] = pose == &"drive"
	if figure != null:
		figure.seated = _figure_motion["seated"]
		figure.driving = pose == &"drive"
		# The seat places a rider: the floor lift stood a gunner in a hatch on the vehicle's own hull box, half a metre up.
		figure.floor_reach = FIGURE_FLOOR_REACH if pose == &"" else 0.0


## Tells the person how this player moves, and advances its clip. Client side. [b]From the drawn state[/b], the same one the body is placed from, so the stride matches the ground covered this frame.
## The weapon kind picks the arms: a gun, a melee weapon (a swing plays the slash over the legs), or empty hands.
func _animate_figure(drawn: GSFpsState, delta: float) -> void:
	if figure == null or body_mesh == null or not body_mesh.visible:
		_figure_frozen = figure != null
		_move_dash = -1.0
		return
	if _figure_frozen:
		# Hidden (your own body in first person) it was not animated: seed it like a first frame, or the first third-person frame
		# eases out of the pose frozen when it was hidden (the frag's raised free arm under a fresh Rail Rifle, real match).
		_figure_frozen = false
		if GSAddonApi.build_level("gs_player_char") >= FIGURE_RESUME_LEVEL:
			figure.resume()

	var queued_stride := _anim_queueing and _riding == &""
	var v := drawn.velocity if queued_stride else _stride_velocity(drawn, delta) * float(_riding == &"")
	# One dictionary per player, rewritten in place: a fresh one per body per frame was 32 dictionaries a frame.
	var motion := _figure_motion
	motion["on_floor"] = drawn.mode == GSFpsState.Mode.GROUND or _riding != &""
	motion["vertical"] = v.y
	motion["crouched"] = drawn.crouch_fraction > 0.5 and _riding == &""
	# The figure lerps its own crouch amount toward this (render side only), so a remote's crouch and slide ease in and out.
	motion["crouch"] = drawn.crouch_fraction * float(_riding == &"")
	motion["sliding"] = _riding == &"" and _drawn_sliding(drawn)
	motion["swimming"] = drawn.mode == swim.mode_id and _riding == &""
	motion["climbing"] = drawn.mode == ladder.mode_id and _riding == &""
	motion["alive"] = is_alive()
	motion["wall_running"] = drawn.is_wall_running() and _riding == &""
	if not queued_stride:
		motion["velocity"] = v
	_figure_moves(drawn)
	var seq := _fire_seq_ending_emote()
	# A rider is animated here: the batch steps its stride from the drawn velocity, which a seat does not have.
	if _anim_queueing and _riding == &"":
		_queue_anim(drawn, delta, seq)
		return
	motion["wall"] = Plane(drawn.wall_normal, drawn.position - drawn.wall_normal * _figure_radius()) if drawn.wall_normal != Vector3.ZERO else Plane()
	# The view's pitch: the upper body, the arms and the gun follow it, so anybody watching
	# reads where this player is aiming.
	motion["aim"] = deg_to_rad(wrapf(drawn.pitch, -180.0, 180.0)) * float(figure.first_person == GSHumanoidOwnView.THIRD)  # your own legs never follow the look; a replicated pitch arrives 0..360
	figure.set_motion(motion)
	# No gun is drawn on a rider (held_may_show), so the arms must not hold one.
	var kind := _figure_hold() if _riding == &"" else HOLD_NONE
	_figure_hold_rest(kind, drawn)
	if AwWeaponNet.uses_between(_figure_fire_seq, seq) > 0 and (kind == HOLD_MELEE or kind == HOLD_GUN and _figure_bashes()):
		_strike_figure()
	_figure_fire_seq = seq

	_animate_windup()
	_step_figure(Vector2(v.x, v.z).length(), delta)


## The fire counter as drawn. A shot, a reload or a switch ends an emote: the gun is on the back through it, and was fired from there.
# hot-script: rules an emote ends on an event; one test a frame while one plays
func _fire_seq_ending_emote() -> int:
	var seq := mirror_fire_seq if mirrored else (weapons.fire_seq % AwWeaponNet.FIRE_SEQ_WRAP if weapons != null else 0)
	if figure.action != &"":
		var busy := mirror_reloading or mirror_switching if mirrored else arsenal != null and (arsenal.is_reloading() or arsenal.is_switching())
		if busy or AwWeaponNet.uses_between(_figure_fire_seq, seq) > 0:
			figure.stop_action()
	return seq


## The velocity the figure strides and leans by: the drawn velocity, its ground part cut to the ground the drawn body really covered since the clip
## last stepped.
func _stride_velocity(drawn: GSFpsState, delta: float) -> Vector3:
	var frame := Engine.get_process_frames()
	if frame == _stride_frame:
		return _stride_v
	_stride_frame = frame
	var v := drawn.velocity
	var p := drawn.position
	var speed := Vector2(v.x, v.z).length()
	var target := 1.0
	if _stride_seeded and delta > 0.0 and speed > STRIDE_MIN_SPEED:
		target = clampf(Vector2(p.x - _stride_from.x, p.z - _stride_from.z).length() / (delta * speed), 0.0, 1.0)
	_stride_from = p
	_stride_seeded = true
	_stride_scale = lerpf(_stride_scale, target, 1.0 - exp(-STRIDE_EASE_HZ * delta)) if target < _stride_scale else target
	# Cut under the stride floor, the body stands: at 0.1 m/s it kept the walk clip frozen mid-stride, legs wide against
	# a pillar; standing, the feet step onto the stance.
	var cut := _stride_scale if speed * _stride_scale >= STRIDE_MIN_SPEED or speed <= STRIDE_MIN_SPEED else 0.0
	_stride_v = Vector3(v.x * cut, v.y, v.z * cut)
	return _stride_v


## Takes the stride the native anim call stepped, from entry [param o] of [param out].
func _take_stride(out: PackedFloat64Array, o: int, drawn: GSFpsState) -> void:
	var v := Vector3(out[o], out[o + 1], out[o + 2])
	_stride_v = v
	_stride_scale = out[o + 3]
	_stride_from = drawn.position
	_stride_seeded = true
	_stride_frame = Engine.get_process_frames()
	_figure_motion["velocity"] = v


## The ground speed below which the stride is not cut (a standing body's drift is the clip's own).
const STRIDE_MIN_SPEED := 0.3
## How fast the stride scale falls to a blocked body's covered ground (per second); it rises at once.
const STRIDE_EASE_HZ := 10.0
var _stride_v := Vector3.ZERO
var _stride_from := Vector3.ZERO
var _stride_seeded := false
var _stride_scale := 1.0
var _stride_frame := -1


## The controller's radius the wall plane is drawn back by.
func _figure_radius() -> float:
	return controller.tunables.radius if controller != null else 0.35


## The figure's hold for the weapon in hand: looked up (catalogue, slot tests) only when the weapon changes.
func _figure_hold() -> int:
	var held_def: GSWeaponDef = arsenal.current_def() if arsenal != null else null
	var id := mirror_weapon if mirrored else (held_def.id if held_def != null else &"")
	if _figure_hold_wait:
		# The gun's model is built a few frames late (deferred build): until it is in the hand the body shows empty hands, not
		# the carry's arms holding nothing (the judge's support arm held out with an empty palm, frame 0 to 12 of a spawn).
		_figure_hold_waited += 1
		if _figure_hold_waited > HOLD_WAIT_FRAMES or _figure_gun_drawn():
			_figure_hold_wait = false
			# The gun is first seen now: eased up from hanging arms, it pointed back over the shoulder for two frames.
			figure.carry.weight = 1.0
	if id != _figure_hold_id or _figure_hold_kind < 0:
		var def := weapon_catalogue().get_def(id) if id != &"" else null
		var picked := HOLD_NONE
		if def != null:
			_figure_throws = def.slot == AwWeaponIds.thrown_slot()
			_figure_fist = grenade_fist(id)
			# A grenade is held as a blade is: in a closed fist, with the arms tucked at a run.
			picked = HOLD_MELEE if _figure_throws or def.slot == AwWeaponIds.SLOT_MELEE else HOLD_GUN
		var was_gun := _figure_hold_kind == HOLD_GUN
		_figure_hold_id = id
		_figure_hold_kind = picked
		_figure_hold_wait = false
		if picked == HOLD_GUN:
			figure.carry.set_class(_carry_class(id))
			_figure_hold_waited = 0
			# Only a gun taken up from empty hands (a spawn): a switch between guns has its own swap to cover the build.
			_figure_hold_wait = not was_gun and not _figure_gun_drawn()
	return HOLD_NONE if _figure_hold_wait else _figure_hold_kind


## How far the hand closes on the grenade [param id], of a whole fist.
static func grenade_fist(id: StringName) -> float:
	return THIN_GRENADE_FIST.get(id, GRENADE_FIST)


## Whether the last use of the hand's weapon was a blow with it rather than a shot: a gun bash.
# hot-script: rules which blow a held weapon deals
func _figure_bashes() -> bool:
	var used: int = mirror_fire_kind if mirrored else (weapons.fire_kind if weapons != null else 0)
	return used == AwWeaponNet.KIND_SWING


## A use of what the hand holds: a blade is swung, a grenade thrown overhand, a gun driven into them.
# hot-script: hook a strike, once per use of the weapon
func _strike_figure() -> void:
	var used: int = mirror_fire_kind if mirrored else (weapons.fire_kind if weapons != null else 0)
	if _figure_throws or used == AwWeaponNet.KIND_THROW:
		_throw_figure()
	elif _figure_hold() == HOLD_GUN:
		if figure.has_method(&"bash"):  # perf-lint: allow dynamic_call an older gs-player-char has no gun bash
			figure.call(&"bash")  # perf-lint: allow dynamic_call once per strike
	else:
		figure.swing()


## Whether the held gun's model is in the hand (or there is no model node to ask).
func _figure_gun_drawn() -> bool:
	# Your own body carries no gun model while you look through its eyes: waited for, its arms hung empty (and a kill view replayed them so).
	var model := held as AwWorldModel
	if figure.first_person != GSHumanoidOwnView.THIRD or model == null or not is_instance_valid(model):
		return true
	return bool(model.describe()["has_model"])


## True from a gun hold being chosen until its model is drawn ([method _figure_hold]).
var _figure_hold_wait := false
var _figure_hold_waited := 0
## How far the hand closes on a grenade, of a whole fist: its body is wider than a handle, and closed further the fingertips came through it.
const GRENADE_FIST := 0.15
## The thinner bodies, which a hand closes further on.
const THIN_GRENADE_FIST: Dictionary[StringName, float] = {&"flash": 0.42, &"incendiary": 0.3, &"smoke": 0.2}
## [method grenade_fist] of the thrown weapon in hand.
var _figure_fist := GRENADE_FIST
## True while the hand holds something thrown ([method _strike_figure]).
var _figure_throws := false
## A gun with no model to draw is not waited for past this many frames.
const HOLD_WAIT_FRAMES := 90


## The carry stance a gun is drawn in by others: the world model's own class for the gun ([method AwWorldModel.carry_class]), a rifle when the
## gun has no art. Without a chosen class the gun arm is drawn but the other hand never takes the foregrip, and the gun reads as held in one hand.
static func _carry_class(id: StringName) -> StringName:
	var klass: Variant = AwWorldModel.carry_class(AwWeaponArtTable.get_art(id))
	return klass if klass is StringName and load(CARRY_SCRIPT).for_class(klass) != null else &"rifle"


## Built once and shared by every figure (the styles are read, never written, by the carry).
static var _styles: Dictionary = {}  # made typed (StringName to the carry script) on first use, as class_styles needs  # perf-lint: allow untyped_array its element type is a script that is loaded by path
## [member _styles_tall]: the match bodies' stances, and what [member _styles] is brought down from.
static var _styles_tall: Dictionary = {}  # perf-lint: allow untyped_array its element type is a script that is loaded by path
## [member _styles_tall] for a body with its head bone high ([method _head_high]): the same stances, the aims brought up to its eye.
static var _styles_high: Dictionary = {}  # perf-lint: allow untyped_array its element type is a script that is loaded by path

## A body whose head bone rests over this, metres on a 1.8 m figure, is drawn in [member _styles_high]. The stock people's rests at about
## 1.0 m under a big head, the match bodies' (fc_swat, fc_military) at about 1.5 m.
const HEAD_HIGH_M := 1.25


## Whether [param fig]'s head bone rests over [constant HEAD_HIGH_M]. Once per body built.
# hot-script: once per body built.
static func _head_high(fig: Node3D, height: float) -> bool:
	var sk: Skeleton3D = fig.call(&"skeleton")  # perf-lint: allow dynamic_call once per body built
	var head := sk.find_bone("Head") if sk != null else -1
	if head < 0:
		return false
	var at := sk.get_bone_global_rest(head).origin
	var up: Node = sk
	while up != fig and up is Node3D:
		at = (up as Node3D).transform * at
		up = up.get_parent()
	return at.y > HEAD_HIGH_M * height / 1.8


## [method _carry_styles] for a body with its head bone high. The shared aims are heights for the stock people: on a match body they lowered the
## gun from the ready to the chest, 0.33 m under the head bone, when it aimed.
# hot-script: built once, on first use.
static func _carry_styles_high() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	if not _styles_high.is_empty():
		return _styles_high
	var out := _build_carry_styles_tall().duplicate()  # perf-lint: allow alloc built once, on first use
	for kind: StringName in out:
		var c: Resource = out[kind]
		if kind in LONG_GUNS:
			c = c.duplicate()  # perf-lint: allow alloc built once, on first use
			# Sights just under the eye, gun along the look, fore-end within the support hand's reach.
			c.aim_grip = Vector3(0.05, 1.48 if c.id == &"sniper" else 1.50, -0.20)
			c.aim_turn = Vector3(0.0, 8.0, 0.0)
			out[kind] = c
	_styles_high = HoldTuning.build_tuned_styles(out, "high:")
	return _styles_high


## The stock people's stances: [method _build_carry_styles_tall] brought down to their shoulders. All heights are on a 1.8 m figure: the stock body
## is a big head on a short trunk, its shoulder at 0.83 m, its chin near 0.96 m and its eye near 1.30 m (a match body's are far higher), so the
## tall heights, and anything over about 0.9 m, held every gun across its face. Ready under the shoulder, muzzle down and across; aim with the
## grip just ahead of the chin, so the sights come up to the eye.
static func _carry_styles() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	return _styles if not _styles.is_empty() else _build_carry_styles()


static func _build_carry_styles() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	_styles = _build_carry_styles_tall().duplicate()  # perf-lint: allow alloc built once, on first use
	for kind: StringName in _styles:
		var c: Resource = _styles[kind].duplicate()  # perf-lint: allow alloc built once, on first use
		if kind == &"heavy":
			# No higher than the chest: the crouch folds it, and a minigun held at the hip dragged its ammo box on the floor.
			# On the body's middle line and well ahead of it, barrels straight: 9 cm out to the right and close in, the support forearm
			# lay level across the belly to reach the gun's top (and the firing hand hung at the hip bone).
			_build_grips(c, Vector3(0.0, 0.64, -0.28), Vector3(0.0, 0.64, -0.28), Vector3(0.0, 0.62, -0.28))
			c.ready_turn = Vector3(-4.0, 0.0, 0.0)
			c.aim_turn = Vector3.ZERO
			c.sprint_turn = Vector3(-8.0, 0.0, 0.0)
		elif kind == &"launcher":
			# On the shoulder, its underside sunk a little into it: any higher it reads as held at the chin, and further out
			# than 0.19 m it hung beside the arm, resting on nothing.
			_build_grips(c, Vector3(0.195, 0.79, -0.20), Vector3(0.195, 0.80, -0.20), Vector3(0.195, 0.78, -0.20))
			c.reload_grip = Vector3(0.18, 0.70, -0.25)
			c.swap_grip = Vector3(0.22, 0.72, -0.21)
		elif kind == &"pistol":
			_build_grips(c, Vector3(0.09, 0.70, -0.30), Vector3(0.06, 1.10, -0.42), Vector3(0.15, 0.70, -0.24))
			c.reload_grip = Vector3(0.08, 0.74, -0.28)
			c.swap_grip = Vector3(0.14, 0.48, -0.20)
			c.swap_turn = Vector3(-55.0, 0.0, 0.0)
		else:
			# A low ready, the stock under the armpit, the muzzle down and across.
			# Aimed, the sights stand at the right eye; the Rail Rifle's grip is a little lower, its scope sits that much higher.
			var aim := Vector3(0.13, 1.04, -0.27) if c.id == &"sniper" else Vector3(0.12, 1.08, -0.28)
			_build_grips(c, Vector3(0.12, 0.66, -0.22), aim, Vector3(0.13, 0.63, -0.23))
			# The Rail Rifle keeps the tall style's flat cant, its grip just under the shoulder: at the others' 0.66 m its long barrel
			# pointed 20-30 degrees at the floor (FC judge, real_match charge_rifle round 8; headless_figure_carry run_rail).
			if c.id == &"sniper":
				c.ready_grip = Vector3(0.12, 0.80, -0.23)
				c.sprint_grip = Vector3(0.12, 0.78, -0.23)
			else:
				c.ready_turn = Vector3(-24.0, 46.0, 18.0)
				c.sprint_turn = Vector3(-28.0, 40.0, 26.0)
				# Held low, the gun arm needs the whole of the chest's twist and a longer stride sway to stay out past the shoulder
				# and swinging for whoever it runs at (headless_figure_carry run_rifle_wide).
				c.follow = 1.0
				c.run_sway = Vector3(0.045, 0.035, 14.0)
			c.aim_turn = Vector3(0.0, 8.0, 0.0)
			# Under the shoulder through the walk too: at 0.74 the thinner stock bodies' hand rode level with it (headless_figure_reload).
			c.reload_grip = Vector3(0.11, 0.70, -0.25)
			c.reload_turn = Vector3(-6.0, 26.0, 20.0)
			c.swap_grip = Vector3(0.15, 0.46, -0.18)
			c.swap_turn = Vector3(-50.0, 30.0, 0.0)
			if c.id == &"sniper":
				# Dipped a little from the ready, not hung: at 50 degrees down the Rail Rifle deployed aimed at the floor.
				c.swap_grip = Vector3(0.12, 0.74, -0.23)
				c.swap_turn = Vector3(-6.0, 30.0, 75.0)
			if c.id == &"rifle":
				# The addon's rifle climbs 13 degrees a shot, which put a run aimed up at 22-23 degrees, the line it has to stay under.
				c.kick_climb = 11.0
			if c.id == &"rifle" or c.id == &"sniper":
				# gs-sim 0.2.65 rocks the chest by these (5 and 7 degrees), which stood the Rail Rifle over the shoulder.
				c.body_kick = 2.0
		if kind != &"heavy" and kind != &"launcher":
			# The chin is just over the shoulder: following the look further than this, an aim up stood the hands over the face.
			_cap_aim(c, STOCK_PITCH_UP_DEG)
			# The crouch lift is added past that limit, so the tall styles' 20-30 degrees put the hands over a crouched face.
			c.set(&"crouch_lift", minf(float(c.get(&"crouch_lift")), STOCK_CROUCH_LIFT_DEG))  # perf-lint: allow dynamic_call same API, once per style build
		_styles[kind] = c
	# Here and not on the tall set: the grips above would write over a saved row.
	return HoldTuning.build_tuned_styles(_styles, "")


## A long gun's or sidearm's pitch cap. Where GameSpice Sim can (API 225) it holds only the grip's arc and the muzzle follows the whole look:
## capped whole, a rifle aimed level while its body looked up. Without it the cap is on both.
# hot-script: rules which pitch cap a stock style carries, once per style build
static func _cap_aim(c: Resource, deg: float) -> void:
	var split: bool = ClassDB.class_has_method(&"GSSimFigurePose", &"carry_caps_grip") and &"grip_pitch_up" in c
	c.set(&"grip_pitch_up" if split else &"pitch_up", deg)  # perf-lint: allow dynamic_call gs-player-char API by name, once per style build
	if split:
		c.set(&"pitch_up", 0.0)  # perf-lint: allow dynamic_call same API, once per style build


## The reload choreography by carry class (gs-sim reload kinds), 1 (magazine) where not named.
const RELOAD_KINDS: Dictionary = {&"pistol": 0, &"shotgun": 2, &"heavy": 3, &"launcher": 4}
## The furthest up a stock person's long gun or sidearm follows the look, degrees (match bodies: 12).
const STOCK_PITCH_UP_DEG := 6.0
## How much of the aim stance a look up or down brings to a long gun or sidearm (gs-player-char 193; an older one ignores it). From the low
## ready the rifle got no higher than level under a head tilted right back; at 0.8 the hands and the gun hid the face in a steep
## look up. The kinds not here: all of it.
const LOOK_RAISE: Dictionary = {&"rifle": 0.3, &"smg": 0.3, &"shotgun": 0.3}
## How much of it a shot not down the sights brings (gs-player-char 193): under the eye, and the Rail Rifle, whose top stands high over
## the palm, fires from its ready, or it blocks the view over the shoulder (headless_figure_carry run_rail).
const SHOT_RAISE: Dictionary = {&"rifle": 0.8, &"smg": 0.8, &"shotgun": 0.8, &"sniper": 0.0}
## The most a stock person's muzzle is lifted at a full crouch, degrees.
const STOCK_CROUCH_LIFT_DEG := 9.0


static func _build_grips(c: Resource, ready: Vector3, aim: Vector3, sprint: Vector3) -> void:
	c.ready_grip = ready
	c.aim_grip = aim
	c.sprint_grip = sprint


## FC's match-body stances, for [member GSHumanoidCarryPose.class_styles]: a long gun carried high, a sidearm at a chest-high ready. The shared ready held
## the grip at the hip (0.78 m on a 1.8 m figure) with the muzzle forward, which from behind-right and in front read as a rifle hanging muzzle-up at
## the hip, and its aim (0.86 m) fired from the hip.
static func _build_carry_styles_tall() -> Dictionary:  # perf-lint: allow untyped_array the element type is a script loaded by path
	if not _styles_tall.is_empty():
		return _styles_tall
	# class_styles is a Dictionary[StringName, GSHumanoidCarry]: an untyped one is refused by set(), so type it by the loaded script.
	_styles_tall = Dictionary({}, TYPE_STRING_NAME, &"", null, TYPE_OBJECT, &"Resource", load(CARRY_SCRIPT))  # perf-lint: allow alloc built once, on first use
	var out := _styles_tall
	for kind in LONG_GUNS:
		var c: Resource = load(CARRY_SCRIPT).for_class(kind)
		# Grip high and in, the stock in the shoulder pocket, the muzzle well across the chest so the gun elbow stands out past the
		# shoulder: held straighter and clamped under, a runner coming at you read thin (headless_figure_fit).
		c.ready_grip = Vector3(0.06, 1.27, -0.21)
		c.ready_turn = Vector3(-14.0, 50.0, 0.0)
		# The shared sprint grip (0.88 m) under the sprint's lean drew the gun at the hip, muzzle down across it, and the
		# support hand 0.12-0.18 m off the fore-end. Sprinting, the ready's high port a little lower.
		c.sprint_grip = Vector3(0.06, 1.16, -0.22)
		c.sprint_turn = Vector3(-12.0, 52.0, 0.0)
		if c.id == &"sniper":
			# The marksman and the sniper are held chest high, not at the hip (headless_figure_holds), and canted flat: the Rail Rifle's
			# top stands 0.19 m over the palm, so upright at that height it blocks the view over the shoulder (headless_figure_carry).
			# The aim pose stays the addon's: a shot blends to it, and higher than stock it lifts the gun over the shoulder.
			c.ready_grip = Vector3(0.11, 0.955, -0.24)
			c.ready_turn = Vector3(-2.0, 30.0, 75.0)
			c.sprint_grip = Vector3(0.12, 0.915, -0.25)
			c.sprint_turn = Vector3(-2.0, 30.0, 75.0)
			c.reload_grip = Vector3(0.10, 0.975, -0.26)
			c.reload_turn = Vector3(-6.0, 26.0, 20.0)
			c.swap_grip = Vector3(0.13, 0.895, -0.22)
			c.swap_turn = Vector3(-5.0, 24.0, 75.0)
		c.support = Vector3(0.0, 0.0 if c.id == &"sniper" else -0.02, -0.34 if c.id == &"sniper" else -0.42)
		if c.id != &"sniper":
			# At 1.30 m and 0.36 out the fore-end stood 0.11 m past the support hand's reach and the muzzle 0.3 m over the head bone aimed level;
			# fired 25 degrees up it stood 0.6 m over it, a stick through the helmet from behind and the support arm dragged across the face
			# (headless_figure_fit's rifle checks). Lower and in, at a stock person's cheek (match bodies: _carry_styles_high).
			c.aim_grip = Vector3(0.07, 1.12, -0.17)
			c.aim_turn = Vector3(0.0, 22.0, 0.0)
			# The gun and arms ride the chest's twist and the step's bob, or the upper body looks frozen over running legs.
			# Not the long stock: riding more, it stood over the shoulder.
			c.follow = 0.85
			c.run_sway = Vector3(0.045, 0.035, 9.0)
		# The gun follows the look at most 12 degrees up; the chest still bends with it (the shot's line is the eye's, not the
		# muzzle's). By name: a gs-player-char without pitch_up ignores it.
		_cap_aim(c, 12.0)
		if c.id != &"sniper":
			# The shared reload (0.76 m) and swap (0.58 m, 55 degrees down) drew every long gun's reload and deploy at the hip,
			# one-handed and muzzle down along the thigh (FC judge, real_match shotgun D4, smg D3/D4, rifle D6): both stay at the
			# chest, near level, the magazine well rolled toward the support hand (the shotgun, loaded through the port, rolls less).
			c.reload_grip = Vector3(0.10, 1.16, -0.24)
			c.reload_turn = Vector3(-8.0, 28.0, 12.0 if c.id == &"shotgun" else 24.0)
			c.swap_grip = Vector3(0.10, 1.10, -0.22)
			c.swap_turn = Vector3(-18.0, 28.0, 0.0)
		out[c.id] = c
	out[&"pistol"] = _sidearm_style()
	out[&"launcher"] = _launcher_style()
	out[&"heavy"] = _heavy_style()
	for kind: StringName in out:
		# How each kind reloads (gs-player-char reload_kind; by name, so an older one ignores it): a magazine and charging handle,
		# shells into the shotgun, a belt box for the machine guns, a rocket down the tube. Sidearms keep the plain magazine path:
		# the revolver shares their class, has no handle, and the choreography took its support hand 0.4 m off the gun.
		out[kind].set(&"reload_kind", RELOAD_KINDS.get(kind, 1))  # perf-lint: allow dynamic_call once per style build
		if kind == &"pistol" or kind in LONG_GUNS:
			out[kind].set(&"look_raise", LOOK_RAISE.get(kind, 1.0))  # perf-lint: allow dynamic_call same API, once per style build
			out[kind].set(&"shot_raise", SHOT_RAISE.get(kind, 1.0))  # perf-lint: allow dynamic_call same API, once per style build
	return out


## The minigun at the hip, in front of the body. The shared carry held the grip level with the spine, so the firing forearm
## ran behind the back and the housing through the belt, and a sprint hung the gun at the thigh. The support hand holds the
## housing's left side: on its top, with the gun out at the right, that forearm crossed the belly.
static func _heavy_style() -> Resource:
	var c: Resource = load(CARRY_SCRIPT).for_class(&"heavy")
	_build_grips(c, Vector3(0.06, 1.09, -0.24), Vector3(0.06, 1.10, -0.24), Vector3(0.06, 1.06, -0.24))
	c.ready_turn = Vector3(-4.0, 4.0, 0.0)
	c.aim_turn = Vector3(0.0, 4.0, 0.0)
	c.sprint_turn = Vector3(-10.0, 8.0, 0.0)
	c.support = Vector3(-0.20, -0.09, -0.18)
	# Capped: uncapped the gun swung up with the look, over the head on a short body.
	c.set(&"pitch_up", 5.0)  # perf-lint: allow dynamic_call gs-player-char 107 API, once per style build
	return c


## The rocket launcher, shouldered (gs-player-char 112 names it its own class; an older one reads it as the heavy hip carry and never looks this up).
## The heavy carry held it at the hip and sprinted it at the thigh, turned 30 degrees down and across: from behind one-handed with the bell to the
## floor, from in front a tube across the waist (FC judge, real_match launcher D1, D2).
static func _launcher_style() -> Resource:
	var c: Resource = load(CARRY_SCRIPT).for_class(&"launcher")
	c.ready_grip = Vector3(0.11, 1.40, -0.17)
	c.ready_turn = Vector3(0.0, 2.0, 0.0)
	c.aim_grip = Vector3(0.11, 1.41, -0.17)
	c.aim_turn = Vector3(0.0, 2.0, 0.0)
	c.sprint_grip = Vector3(0.11, 1.39, -0.17)
	c.sprint_turn = Vector3(6.0, 6.0, 0.0)
	# Reloading brings it down to the chest, still along the look: on the shoulder the firing hand sat 15 cm under the head bone and the
	# tube across the face. Barely turned: 16 degrees across with a drop read from in front as the tube snapping vertical (FC judge,
	# launcher D3, D4, lane B3).
	c.reload_grip = Vector3(0.12, 1.24, -0.23)
	c.reload_turn = Vector3(-4.0, 6.0, 2.0)
	c.swap_grip = Vector3(0.11, 1.30, -0.19)
	c.swap_turn = Vector3(0.0, 6.0, 0.0)
	c.set(&"pitch_up", 12.0)  # perf-lint: allow dynamic_call gs-player-char 107 API, once per style build
	return c


## The pistol and revolver carry, raised. The shared one held the grip at the belt (ready 0.76 m, turned 35 degrees down) and at port arms on a sprint
## (0.60 m, 65 degrees down): a probe measured the muzzle 32 degrees down at 0.50 m standing, 39 on a run and 74 degrees down at 0.14 m, by the knee,
## sprinting, and the aim fired from the hip (0.90 m).
static func _sidearm_style() -> Resource:
	var c: Resource = load(CARRY_SCRIPT).for_class(&"pistol")
	c.ready_grip = Vector3(0.06, 1.18, -0.34)
	c.ready_turn = Vector3(-8.0, 4.0, 0.0)
	c.aim_grip = Vector3(0.06, 1.38, -0.48)
	c.sprint_grip = Vector3(0.14, 1.28, -0.22)
	c.sprint_turn = Vector3(-10.0, 8.0, 0.0)
	c.reload_grip = Vector3(0.08, 1.12, -0.30)
	c.swap_grip = Vector3(0.14, 1.10, -0.22)
	c.swap_turn = Vector3(-18.0, 0.0, 0.0)
	return c


## Hands the figure its hold and the sprint flag: a blade or empty hands pump the free arm with it, and a gun goes to port
## arms and the sprint clip only on a real sprint. Without the flag every run past the run speed was drawn as a sprint, the
## gun at port arms and the body in the sprint's deep lean (SWAT judge, fc-swat-gait-arms-1).
func _figure_hold_rest(kind: int, drawn: GSFpsState) -> void:
	figure.set_hold(kind)
	_figure_motion["sprinting"] = _sprinting_from_wire(drawn) if mirrored else drawn.sprinting


## [code]sprinting[/code] is not on the wire: another player's sprint is read from the buttons that are.
func _sprinting_from_wire(drawn: GSFpsState) -> bool:
	var held := drawn.previous_buttons
	return (held & GSFpsCommand.BUTTON_SPRINT) != 0 and (held & (GSFpsCommand.BUTTON_CROUCH | GSFpsCommand.BUTTON_WALK)) == 0 \
		and drawn.horizontal_speed() > 1.0


## Queues this body's motion numbers for the one native anim call of [method close_render_batch]. The queues keep
## their size between frames (written by index, cut to the count at the call), so a steady crowd allocates nothing.
func _queue_anim(drawn: GSFpsState, delta: float, seq: int) -> void:
	var i := _q_anim_n
	_q_anim_n += 1
	if _q_anim.size() < _q_anim_n:
		_q_anim.resize(_q_anim_n)
		_q_anim_drawn.resize(_q_anim_n)
		_q_anim_delta.resize(_q_anim_n)
	const width := ANIM_IN + STRIDE_IN
	if _q_anim_rows.size() < _q_anim_n * width:
		_q_anim_rows.resize(_q_anim_n * width)
	_q_anim[i] = self
	_q_anim_drawn[i] = drawn
	_q_anim_delta[i] = delta
	var stepped := _stride_frame == Engine.get_process_frames()
	var v := drawn.velocity if not stepped else _stride_v
	var p := drawn.position
	var n := drawn.wall_normal
	var r := i * width
	var rows := _q_anim_rows
	rows[r] = v.x
	rows[r + 1] = v.y
	rows[r + 2] = v.z
	rows[r + 3] = p.x
	rows[r + 4] = p.y
	rows[r + 5] = p.z
	rows[r + 6] = n.x
	rows[r + 7] = n.y
	rows[r + 8] = n.z
	rows[r + 9] = _figure_radius()
	rows[r + 10] = wrapf(drawn.pitch, -180.0, 180.0)
	rows[r + 11] = _figure_fire_seq
	rows[r + 12] = seq
	rows[r + 13] = 1.0 if _figure_hold() == HOLD_MELEE or _figure_bashes() else 0.0
	_figure_fire_seq = seq
	rows[r + 14] = _stride_from.x
	rows[r + 15] = _stride_from.z
	rows[r + 16] = -1.0 if stepped else (1.0 if _stride_seeded else 0.0)
	rows[r + 17] = _stride_scale
	rows[r + 18] = delta


## Hands the figure what the native anim call answered: [param out] from [param o], seven values (speed, aim, wall plane
## normal and d, swing).
func _apply_anim(out: PackedFloat64Array, o: int, drawn: GSFpsState, delta: float) -> void:
	_take_stride(out, o + ANIM_OUT, drawn)
	_figure_motion["wall"] = Plane(Vector3(out[o + 2], out[o + 3], out[o + 4]), out[o + 5])
	_figure_motion["aim"] = out[o + 1]
	figure.set_motion(_figure_motion)
	var kind := HOLD_NONE if _figure_hold_wait else _figure_hold_kind
	_figure_hold_rest(kind, drawn)
	if out[o + 6] != 0.0:
		_strike_figure()
	_animate_windup()
	_step_figure(out[o], delta)


## Runs every queued anim row through gs-sim in one call and hands each figure its numbers.
static func _apply_queued_anim() -> void:
	var n := _q_anim_n
	if n == 0:
		return
	_q_anim_n = 0
	_q_anim_rows.resize(n * (ANIM_IN + STRIDE_IN))
	var out: PackedFloat64Array = _render.stride_anim(_q_anim_rows, AwWeaponNet.FIRE_SEQ_WRAP)
	for i in n:
		var body = _q_anim[i]  # perf-lint: allow untyped_var this script, which has no class_name (pack delivery)
		if is_instance_valid(body) and body.figure != null:
			body._apply_anim(out, i * (ANIM_OUT + STRIDE_OUT), _q_anim_drawn[i], _q_anim_delta[i])
	_q_anim.fill(null)
	_q_anim_drawn.fill(null)


## What the hand holds leaves it, on the figure: a blade is flicked from the ear, a grenade lobbed.
# hot-script: hook a throw, told once per use
func _throw_figure() -> void:
	figure.set(&"throws_blade", not _figure_throws)  # perf-lint: allow dynamic_call an older gs-player-char throws all alike
	figure.throw_release()


## The knife throw's wind-up on the figure and the view model, and the release when it ends with the knife away
## from the hand (a throw), not on a cancel (a death or a switch leaves it in hand or the figure's own reset).
func _animate_windup() -> void:
	# A figure rests at no wind-up; the hands are told each time, as a gun put away mid-throw keeps its last one.
	if windup >= 0.0 or _windup_was >= 0.0:
		figure.set_throw_charge(windup)
	var hands := weapons.view_model() if weapons != null else null
	if hands != null:
		hands.on_windup(windup)
	if _windup_was >= 0.0 and windup < 0.0 and is_alive():
		_throw_figure()
		# The owner's knife leaves on the server, so no throw outcome reaches the hands; the release plays from here.
		if hands != null and hands.has_method(&"on_throw"):
			hands.call(&"on_throw")
	_windup_was = windup


## Moves the camera from the eye to behind it, and draws the body where the eye is. Swept from the eye, not set: gs-core's [GSCameraProbe] pulls the camera in ahead of a wall it is swinging toward and eases it back out; a camera simply placed 2.6 m back spends every corner inside the corner.
## The body is placed on the drawn feet every frame, not left on this node: this node is moved by the tick, and a body drawn at the tick under a camera drawn per frame shakes.
func _place_third_person(drawn: GSFpsState, delta: float) -> void:
	if _tp_probe == null:
		_tp_probe = GSCameraProbe.new(camera.get_world_3d(), third_person_mask)
	_tp_probe.collision_mask = third_person_mask
	var pivot := view.global_position
	var wanted := pivot + camera.global_basis * THIRD_PERSON_OFFSET
	camera.global_position = _tp_probe.resolve(pivot, wanted, delta)

	if body_mesh != null:
		body_mesh.global_position = drawn.position
		_pose_body(drawn, drawn.yaw, delta)


## Whether the body is drawn sliding: the replicated slide timer (net_flags), for bots, humans and remote copies alike.
func _drawn_sliding(drawn: GSFpsState) -> bool:
	return (drawn.move_flags() & GSFpsState.Move.SLIDE) != 0 and drawn.mode == GSFpsState.Mode.GROUND


