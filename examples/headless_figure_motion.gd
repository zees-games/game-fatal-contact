extends RefCounted

## Somebody else's gun, frame by frame, through everything a body does in a match: standing, running, sprinting, a slide, a jump, a wall run, weapon
## swaps, a reload, firing, a death and a respawn.

const FcPlayer := preload("../game/fc_player.gd")
const FcContent := preload("../game/fc_content.gd")
const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")

## The most the drawn gun may turn against the figure from one 64 Hz frame to the next (gs-player-char's carry check holds
## its own figure to the same at 60 Hz).
const MAX_TURN_DEG := 20.0
## Frames after a weapon change or a respawn before the gun must be in the hand (a deferred build waits a frame or two).
const SETTLE_FRAMES := 8
## Frames after a death before the gun must be gone.
const DEATH_FRAMES := 2
## The most the left hand may jump against the figure in one frame (metres) while a two-handed gun is drawn and settled.
const MAX_HAND_JUMP_M := 0.25
## The steepest the drawn barrel may stand against the figure in the climb phase (degrees from level): with the carry off on
## a ladder the climb clip's raised arms held the gun straight up (owner footage 4Rrf); gs-player-char API 94 carries it.
const MAX_CLIMB_BARREL_DEG := 45.0
## The highest a sidearm's muzzle may point on a ladder (degrees above level): it is carried down, never at the sky.
const MAX_CLIMB_MUZZLE_UP_DEG := 20.0
## A gun slung on a climber's back is at least this far behind the line of the shoulders.
const MIN_STOWED_BEHIND_M := 0.05
const STEP := 1.0 / 64.0

var suite: GSGameCheckSuite
var game: Node

var _prev_basis := Basis()
var _prev_id: StringName = &""
var _prev_drawn := false
var _prev_hand := Vector3.INF
var _since_change := 0
var _since_death := 0
var _worst := {}
var _hidden := {}
var _flips := {}
var _hand_jump := {}
var _unsupported := {}
var _wall_frames := 0
var _trace_frame := 0
var _slide_frames := 0
## Settled frames a two-handed gun was drawn, and how many of them measured the support hand: the support checks are
## vacuous without them.
var _two_frames := 0
var _hand_frames := 0
var _ids_seen := {}
var _climb_frames := 0
var _stowed := {}
var _behind := {}
## The steepest the gun's barrel points off the figure's level once settled, per phase (degrees).
var _steep := {}
## The highest the barrel points above level, per phase (signed, unlike [member _steep]).
var _up := {}


func _init(p_suite: GSGameCheckSuite, p_game: Node) -> void:
	suite = p_suite
	game = p_game


func run(target: FcPlayer) -> void:
	print("arena: a body's gun frame by frame through moving, swapping, a wall run and a death")
	var killer: FcPlayer = game.player_for(1)
	killer.controller.teleport(Vector3(60.0, 0.05, 60.0), 0.0, 0.0)
	# Along the west perimeter wall's inner face (x = -150), heading north.
	_respawn(target, Vector3(-140.0, 0.05, 100.0), 0.0)
	await _phase(target, "stand", 64, func(_i: int, c: GSFpsCommand, _w: GSWeaponCommand) -> void: c.move = Vector2.ZERO)
	await _phase(target, "run", 64, func(_i: int, c: GSFpsCommand, _w: GSWeaponCommand) -> void: c.move = Vector2(0, 1))
	await _phase(target, "sprint", 96, func(_i: int, c: GSFpsCommand, _w: GSWeaponCommand) -> void:
		c.move = Vector2(0, 1)
		c.buttons = GSFpsCommand.BUTTON_SPRINT)
	await _phase(target, "slide", 64, func(_i: int, c: GSFpsCommand, _w: GSWeaponCommand) -> void:
		c.move = Vector2(0, 1)
		c.buttons = GSFpsCommand.BUTTON_SPRINT | GSFpsCommand.BUTTON_CROUCH)
	await _phase(target, "jump", 96, func(i: int, c: GSFpsCommand, _w: GSWeaponCommand) -> void:
		c.move = Vector2(0, 1)
		c.buttons = GSFpsCommand.BUTTON_SPRINT | (GSFpsCommand.BUTTON_JUMP if i % 40 == 0 else 0))
	await _climb(target, "climb", AwWeaponIds.SLOT_PRIMARY)
	# The sidearm too: its sprint stance is muzzle-down, steeper than the rifle's, and must not turn up on the rungs.
	await _climb(target, "climb pistol", AwWeaponIds.SLOT_SIDEARM)
	# A sprint along the west wall 1 m off its inner face (x = -150), turning 25 degrees into it early enough that the body
	# carries sideways speed, a slide for the boost (the no-press run needs more than a sprint, as `wall_route_driver.gd`
	# drives it), then a jump: touching the wall in the air that fast starts a run (`wall_run_auto`).
	_respawn(target, Vector3(-149.0, 0.05, 100.0), 0.0)
	await _phase(target, "wall run", 160, func(i: int, c: GSFpsCommand, _w: GSWeaponCommand) -> void:
		c.yaw = 0.0 if i < 24 else 25.0
		c.move = Vector2(0, 1)
		c.buttons = GSFpsCommand.BUTTON_SPRINT | (GSFpsCommand.BUTTON_CROUCH if i >= 36 and i < 48 else 0) \
			| (GSFpsCommand.BUTTON_JUMP if i == 48 else 0))
	_respawn(target, Vector3(-120.0, 0.05, 100.0), 0.0)
	for slot: int in [AwWeaponIds.SLOT_PRIMARY, 2, AwWeaponIds.SLOT_MELEE, 4, 5, AwWeaponIds.SLOT_PRIMARY]:
		await _phase(target, "swap", 72, func(i: int, c: GSFpsCommand, w: GSWeaponCommand) -> void:
			c.move = Vector2(0, 1) if slot % 2 == 0 else Vector2.ZERO
			w.slot = slot if i < 4 else 0)
	await _phase(target, "fire", 96, func(i: int, c: GSFpsCommand, w: GSWeaponCommand) -> void:
		c.move = Vector2(1, 0)
		w.buttons = GSWeaponCommand.BUTTON_ATTACK if i % 8 < 4 else 0)
	await _phase(target, "reload", 160, func(i: int, c: GSFpsCommand, w: GSWeaponCommand) -> void:
		c.move = Vector2(0, 1)
		w.buttons = GSWeaponCommand.BUTTON_RELOAD if i < 4 else 0)
	await _phase(target, "next", 160, func(i: int, c: GSFpsCommand, w: GSWeaponCommand) -> void:
		c.move = Vector2(0, 1)
		c.buttons = GSFpsCommand.BUTTON_SPRINT
		w.buttons = GSWeaponCommand.BUTTON_NEXT if i % 40 == 0 else 0)
	_kill(target, killer)
	await _phase(target, "dead", 96, func(_i: int, _c: GSFpsCommand, _w: GSWeaponCommand) -> void: pass)
	_respawn(target, Vector3(-120.0, 0.05, 60.0), 0.0)
	await _phase(target, "respawn", 96, func(_i: int, c: GSFpsCommand, _w: GSWeaponCommand) -> void: c.move = Vector2(0, 1))
	_report()


## A ladder in the open, 0.3 m deep and 5 m tall, its face to the east: walking west into it grabs it (bots climb the
## converted maps' ladders, and the 4Rrf footage saw a climbing bot's shotgun stood on end). Climbed with the gun in [param slot].
func _climb(target: FcPlayer, phase: String, slot: int) -> void:
	var mech := FcMapMechanics.new()
	mech.ladders.append(AABB(Vector3(-130.3, 0.0, 99.5), Vector3(0.3, 5.0, 1.0)))
	var no_mech: Variant = game.map.mechanics
	game.map.mechanics = mech
	_use_map_volumes_all()
	_respawn(target, Vector3(-129.5, 0.05, 100.0), 90.0)
	await _phase(target, phase, 96, func(i: int, c: GSFpsCommand, w: GSWeaponCommand) -> void:
		c.yaw = 90.0
		c.move = Vector2(0, 1)
		w.slot = slot if i < 4 else 0)
	game.map.mechanics = no_mech
	_use_map_volumes_all()


## As a map change does: every player reads the volumes again. gs-sim's roster turn runs one ladder for all of them, told from
## whichever player it has at hand.
func _use_map_volumes_all() -> void:
	for p: FcPlayer in game.players():
		p._use_map_volumes()


## How far the gun is stowed on a ladder phase (0 to 1). On a ladder GameSpice Sim puts the hands on the rungs and the gun on the
## back, muzzle up over the shoulder: the barrel limits are for a gun in the hands, and a stowed one has to be on the back instead.
func _stow_of(fig: Node3D, weapon: Node3D, phase: String, drawn: bool) -> float:
	var stow := float(fig.get(&"_traverse_weight")) if phase.begins_with("climb") else 0.0
	if drawn and stow >= 0.999:
		_note_stowed(fig, weapon, phase)
	return stow


## How far behind the line of the shoulders the stowed gun's origin is: the figure faces -Z.
func _note_stowed(fig: Node3D, weapon: Node3D, phase: String) -> void:
	var sk: Skeleton3D = fig.call(&"skeleton")
	var into := fig.global_transform.affine_inverse()
	var left: Vector3 = into * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("UpperArm.L"))).origin
	var right: Vector3 = into * (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("UpperArm.R"))).origin
	var behind: float = (into * weapon.global_position).z - (left.z + right.z) * 0.5
	_stowed[phase] = _stowed.get(phase, 0) + 1
	_behind[phase] = minf(_behind.get(phase, INF), behind)


## Prints what each phase drew and checks it.
func _report() -> void:
	print("  climb frames %d; steepest barrel per phase: %s" % [_climb_frames, _steep])
	for phase: String in _worst.keys():
		print("  %s: worst gun turn %.1f deg/frame, %d hidden frames, %d flips, worst left-hand jump %.2f m, %d unsupported frames" % [
			phase, _worst[phase], _hidden.get(phase, 0), _flips.get(phase, 0), _hand_jump.get(phase, 0.0), _unsupported.get(phase, 0)])
	print("  guns drawn: %s; %d frames drawn wall running, %d sliding; %d settled two-handed frames, %d with the support hand measured" % [
		", ".join(_ids_seen.keys()), _wall_frames, _slide_frames, _two_frames, _hand_frames])
	suite._check(_two_frames >= 64, "a two-handed gun is drawn settled long enough to judge the support hand", "%d frames" % _two_frames)
	suite._check(_hand_frames >= 64, "the support hand is measured on those frames", "%d frames" % _hand_frames)
	suite._check(_ids_seen.size() >= 3, "the swaps draw at least three guns", str(_ids_seen.keys()))
	suite._check(_wall_frames >= 8, "the wall-run phase draws a wall run", "%d frames" % _wall_frames)
	suite._check(_slide_frames >= 8, "the slide phase draws a slide", "%d frames" % _slide_frames)
	suite._check(_climb_frames >= 8, "the climb phase draws a ladder climb", "%d frames" % _climb_frames)
	for phase: String in ["climb", "climb pistol"]:
		if ClassDB.class_exists(&"GSSimTraverse"):
			suite._check(_stowed.get(phase, 0) >= 8 and _behind.get(phase, -INF) >= MIN_STOWED_BEHIND_M, "%s: the gun is slung on the back, clear of the hands on the rungs" % phase,
				"%d frames, at least %.2f m behind the shoulders (over %.2f)" % [_stowed.get(phase, 0), _behind.get(phase, -INF), MIN_STOWED_BEHIND_M])
		suite._check(_steep.get(phase, 0.0) <= MAX_CLIMB_BARREL_DEG, "%s: the barrel stays within %.0f deg of level, not up at the sky" % [phase, MAX_CLIMB_BARREL_DEG],
			"steepest %.1f deg" % _steep.get(phase, 0.0))
	suite._check(_up.get("climb pistol", 0.0) <= MAX_CLIMB_MUZZLE_UP_DEG, "climb pistol: the muzzle never rises above %.0f deg" % MAX_CLIMB_MUZZLE_UP_DEG,
		"highest %.1f deg" % _up.get("climb pistol", 0.0))
	for phase: String in _worst.keys():
		suite._check(_flips.get(phase, 0) == 0, "%s: the gun never turns over %.0f deg against the figure between frames" % [phase, MAX_TURN_DEG],
			"%d flips, worst %.1f deg" % [_flips.get(phase, 0), _worst[phase]])
		suite._check(_hidden.get(phase, 0) == 0, "%s: the gun is in a live, settled body's hand every frame" % phase, "%d frames missing" % _hidden.get(phase, 0))
		suite._check(_unsupported.get(phase, 0) == 0, "%s: a drawn two-handed gun always gives the support hand a finite target" % phase,
			"%d frames" % _unsupported.get(phase, 0))
		suite._check(_hand_jump.get(phase, 0.0) <= MAX_HAND_JUMP_M, "%s: the support hand never jumps over %.2f m in a frame" % [phase, MAX_HAND_JUMP_M],
			"%.2f m" % _hand_jump.get(phase, 0.0))


func _respawn(target: FcPlayer, at: Vector3, yaw: float) -> void:
	if target.is_alive():
		target.controller.teleport(at, yaw, 0.0)
	else:
		target.spawn(Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), at), game.current_tick())
	_since_change = 0


func _kill(target: FcPlayer, killer: FcPlayer) -> void:
	var damage := GSDamage.make(killer.player_id, target.player_id, 1000.0, game.combat.damage_type(FcContent.DAMAGE_BULLET))
	damage.weapon_id = &"smg"
	damage.tick = game.current_tick()
	game.combat.apply_damage(damage)
	_since_death = 0


## [param frames] real frames of [param target] driven by [param drive] (frame index, movement and weapon command).
func _phase(target: FcPlayer, phase: String, frames: int, drive: Callable) -> void:
	_worst[phase] = _worst.get(phase, 0.0)
	for i in frames:
		var cmd := GSFpsCommand.new()
		cmd.yaw = target.controller.state.yaw
		var wcmd := GSWeaponCommand.new()
		drive.call(i, cmd, wcmd)
		game.tick({1: [GSFpsCommand.new(), GSWeaponCommand.new()], 2: [cmd, wcmd]})
		target.present(STEP)
		await suite.get_tree().process_frame
		_sample(target, phase)


func _sample(target: FcPlayer, phase: String) -> void:
	var held := target.held as AwWorldModel
	var fig: Node3D = target.figure
	if held == null or fig == null:
		return
	var alive := target.is_alive()
	var def: Variant = target.arsenal.current_def() if target.arsenal != null else null
	var id: StringName = def.id if def != null else &""
	var melee: bool = def != null and int(def.get(&"slot")) == AwWeaponIds.SLOT_MELEE
	var switching: bool = target.arsenal != null and target.arsenal.is_switching()
	if id != _prev_id or switching or not alive:
		_since_change = 0
	else:
		_since_change += 1
	_since_death = 0 if alive else _since_death + 1
	var state: GSFpsState = target.controller.state
	if state.is_wall_running():
		_wall_frames += 1
	if phase == "wall run" and _wall_frames == 0 and _trace_frame % 6 == 0 and _trace_frame < 120:
		# Why a run did not start, should it not: where the body is, how fast, on what.
		print("    wall run trace %d: at (%.2f, %.2f, %.2f) along %.2f m/s, grounded %s" % [_trace_frame, state.position.x, state.position.y,
			state.position.z, Vector2(state.velocity.x, state.velocity.z).length(), state.is_grounded()])
	if phase == "wall run":
		_trace_frame += 1
	if state.mode == target.ladder.mode_id:
		_climb_frames += 1
	if target._drawn_sliding(state):
		_slide_frames += 1

	var weapon: Node3D = held._weapon
	var drawn := held.is_visible_in_tree() and weapon != null and is_instance_valid(weapon) and weapon.is_visible_in_tree()
	if drawn and id != &"":
		_ids_seen[id] = true
	if not alive:
		if _since_death > DEATH_FRAMES and drawn:
			_hidden[phase] = _hidden.get(phase, 0) + 1
			if _hidden[phase] <= 3:
				print("    %s: frame drawn on a dead body" % phase)
	elif _since_change > SETTLE_FRAMES and id != &"" and held.equipped() == id and target.held_may_show() and not drawn:
		_hidden[phase] = _hidden.get(phase, 0) + 1
		if _hidden[phase] <= 3:
			print("    %s %s: gun missing (holder visible %s, weapon %s, deferred %s)" % [phase, id, held.is_visible_in_tree(),
				weapon != null, held._deferred])

	var rel := Basis()
	var stow := _stow_of(fig, weapon, phase, drawn)
	if drawn:
		rel = (fig.global_transform.basis.orthonormalized().inverse() * weapon.global_transform.basis.orthonormalized())
		if _since_change > SETTLE_FRAMES and not melee and stow <= 0.0:
			_up[phase] = maxf(_up.get(phase, -90.0), rad_to_deg(asin(clampf((rel * Vector3.FORWARD).y, -1.0, 1.0))))
			_steep[phase] = maxf(_steep.get(phase, 0.0), rad_to_deg(asin(clampf(absf((rel * Vector3.FORWARD).y), 0.0, 1.0))))
		if _prev_drawn and _prev_id == id and _since_change > 0 and not melee:
			var turn := rad_to_deg((_prev_basis.inverse() * rel).get_rotation_quaternion().get_angle())
			_worst[phase] = maxf(_worst[phase], turn)
			if turn > MAX_TURN_DEG:
				_flips[phase] = _flips.get(phase, 0) + 1
				if _flips[phase] <= 3:
					print("    %s %s: gun turned %.0f deg in a frame (since change %d)" % [phase, id, turn, _since_change])

	var two: bool = drawn and held._two_art
	if two and _since_change > SETTLE_FRAMES:
		_two_frames += 1
		var grip: Vector3 = fig.get(&"support_point")
		if not grip.is_finite():
			_unsupported[phase] = _unsupported.get(phase, 0) + 1
			if _unsupported[phase] <= 3:
				print("    %s %s: support target %s while drawn" % [phase, id, grip])
	var hand := _left_hand(fig)
	if two and _since_change > SETTLE_FRAMES and _prev_hand.is_finite() and hand.is_finite():
		_hand_frames += 1
		_hand_jump[phase] = maxf(_hand_jump.get(phase, 0.0), hand.distance_to(_prev_hand))
		if hand.distance_to(_prev_hand) > MAX_HAND_JUMP_M:
			print("    %s %s: support hand moved %.2f m (%s -> %s), wall running %s, sliding %s, grounded %s, speed %.1f, support %s" % [phase, id,
				hand.distance_to(_prev_hand), _prev_hand, hand, state.is_wall_running(), target._drawn_sliding(state), state.is_grounded(),
				state.velocity.length(), fig.get(&"support_point")])
	_prev_hand = hand if two else Vector3.INF
	_prev_basis = rel
	_prev_id = id
	_prev_drawn = drawn


## The left hand's place in the figure's frame, or INF without a skeleton.
func _left_hand(fig: Node3D) -> Vector3:
	var sk: Skeleton3D = fig.call(&"skeleton") if fig.has_method(&"skeleton") else null
	if sk == null:
		return Vector3.INF
	var bone := -1
	for bone_name: String in ["Hand.L", "HandL", "Middle1.L"]:
		bone = sk.find_bone(bone_name)
		if bone >= 0:
			break
	if bone < 0:
		return Vector3.INF
	var at := sk.global_transform * sk.get_bone_global_pose(bone).origin
	return fig.global_transform.affine_inverse() * at

