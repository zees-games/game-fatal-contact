extends RefCounted
## Carrying a flag: the drop key, a thrown flag's flight, the one-handed rule, and where the flag is held.
## The server runs the rules; a client learns them from the ctf wire ("fc") and only draws.

const FcGlassTrace := preload("fc_glass_trace.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## A carrier holds only one-handed items: the melee weapon, the sidearm and the thrown slot (fc_ctf_one_hand).
static var one_hand := true
## The drop key drops a carried flag ahead of the aim (fc_ctf_drop_key).
static var drop_key := true
## Metres a second a dropped flag leaves the hand at, along the aim, on top of the carrier's own speed (fc_ctf_drop_speed).
static var drop_speed := 4.0
## A dropped flag falls, slides and bounces (fc_ctf_flag_physics); off, it is put on the floor at once.
static var physics := true
## This client holds its own flag in the right hand (cl_lefthand); in first person only, as others are not told.
static var left_handed := false

const GRAVITY := 20.0
## Metres a second lost each second sliding on the floor.
const FRICTION := 7.0
## Share of the speed kept off a wall or a hard landing.
const BOUNCE := 0.35
## The flag's foot is a ball this wide; probes start this far above it.
const RADIUS := 0.2
const BODY_UP := 0.3
## How far ahead of the eye the flag leaves the hand.
const REACH := 0.9
## Falling this fast it left the world: it goes home.
const LOST_SPEED := 60.0


## A server setting by its name, for the cvars.
static func setting(key: String) -> Variant:
	match key:
		"one_hand": return one_hand
		"drop_key": return drop_key
		"drop_speed": return drop_speed
		"physics": return physics
	return null


static func set_setting(key: String, text: String) -> void:
	match key:
		"one_hand": one_hand = text.to_float() != 0.0
		"drop_key": drop_key = text.to_float() != 0.0
		"drop_speed": drop_speed = maxf(text.to_float(), 0.0)
		"physics": physics = text.to_float() != 0.0


## The flag [param id] carries, or null.
static func carried(game, id: int) -> GSObjectiveFlag:
	var objectives = game.objectives if game != null else null
	if objectives == null or objectives.ctf == null:
		return null
	return objectives.ctf.carried_by(str(id))


## The slots a carrier may hold, in the order a forced switch tries them.
static func allowed_slots() -> Array[int]:
	return [AwWeaponIds.SLOT_SIDEARM, AwWeaponIds.SLOT_MELEE, AwWeaponIds.thrown_slot()]


## Keeps [param cmd] to the carried slots [param owned]: a key for another is dropped, the wheel goes round these, and a
## hand holding none of them takes the first.
static func restrict(arsenal: GSWeaponArsenal, cmd: GSWeaponCommand, owned: Array[int]) -> void:
	if cmd.slot > 0 and not owned.has(cmd.slot):
		cmd.slot = 0
	var cur := arsenal.current_slot()
	var step := 1 if cmd.is_pressed(GSWeaponCommand.BUTTON_NEXT) else (-1 if cmd.is_pressed(GSWeaponCommand.BUTTON_PREVIOUS) else 0)
	cmd.set_button(GSWeaponCommand.BUTTON_NEXT, false)
	cmd.set_button(GSWeaponCommand.BUTTON_PREVIOUS, false)
	cmd.set_button(GSWeaponCommand.BUTTON_LAST, false)
	if owned.is_empty():
		cmd.slot = 0
		return
	if step != 0 and cmd.slot == 0:
		var ring := owned.duplicate()
		ring.sort()
		var at := ring.find(cur)
		cmd.slot = ring[0] if at < 0 else ring[(at + step + ring.size()) % ring.size()]
	if cmd.slot == 0 and not owned.has(cur):
		cmd.slot = owned[0]


## Both ends, each tick: who carries, for [method filter_command] (the server's rule; a client has it from the wire).
static func mark_carriers(objectives) -> void:
	var game = objectives.game
	# Only the carriers are touched: last tick's are unmarked and this tick's marked (a pass over every player
	# was a str(id) and a player_for each a tick). Marked every tick, so a carrier's new body is marked too.
	var now: Array[int] = []
	if one_hand:
		now = objectives.carrier_ids()
	for id: int in objectives.one_hand_ids:
		var player = game.player_for(id) if not now.has(id) else null
		if player != null:
			player.flag_one_hand = false
	for id in now:
		var player = game.player_for(id)
		if player != null:
			player.flag_one_hand = true
	objectives.one_hand_ids = now


## Server: the drop key while carrying drops the flag ahead of the aim. True when it did (the weapon stays in hand).
static func try_drop(game, id: int, player) -> bool:
	if not drop_key or not game.is_authority:
		return false
	var flag := carried(game, id)
	if flag == null:
		return false
	var eye: Vector3 = player.muzzle_position()
	var aim: Vector3 = player.aim_direction()
	var at := eye + aim * REACH
	var trace = _trace(game)
	if trace != null:
		var hit: GSHitbox.Hit = trace._world_ray(eye, aim, REACH + RADIUS)
		if hit.ok():
			at = eye + aim * maxf(hit.distance - RADIUS, 0.0)
	at += Vector3.DOWN * BODY_UP
	if not physics:
		at = _floor_below(trace, at)
	if not flag.drop(at).ok:
		return false
	var motion: Dictionary = game.objectives.flag_motion
	motion[flag.home_team()] = aim * drop_speed + player.controller.state.velocity if physics else Vector3.INF
	return true


## Server, each tick after the flags advance: a dropped flag in flight falls, slides to a stop and bounces off walls.
## Only its foot moves, so it stays upright. A death drop starts with half the carrier's speed.
# native-twin: GSSimFlagFlight.fly
static func step(objectives, delta: float) -> void:
	var motion: Dictionary = objectives.flag_motion
	var game = objectives.game
	var trace = _trace(game)
	var flight: Object = null
	var asked := false
	for flag: GSObjectiveFlag in objectives.ctf.flags():
		var team: int = flag.home_team()
		if flag.state != GSObjectiveFlag.State.DROPPED:
			motion.erase(team)
			continue
		if not motion.has(team):
			var v := Vector3.ZERO
			var by = game.player_for(int(flag.dropper)) if flag.dropper.is_valid_int() else null
			if by != null and by.controller != null:
				v = by.controller.state.velocity * 0.5
			motion[team] = v if physics else Vector3.INF
		var vel: Vector3 = motion[team]
		if vel == Vector3.INF or trace == null:
			continue
		if not asked:
			asked = true
			flight = _native_flight(trace)
		var rest := false
		if flight != null:
			var got: PackedVector3Array = flight.fly(flag.at, vel, delta)
			flag.at = got[0]
			vel = got[1]
			rest = got[2].x != 0.0
			flown += 1
		else:
			var out := fly(trace, flag.at, vel, delta)
			flag.at = out[0]
			vel = out[1]
			rest = out[2]
		motion[team] = Vector3.INF if rest else vel
		if vel.y < -LOST_SPEED:
			var _home: GSResult = flag.send_home("")
			motion.erase(team)


## GameSpice Sim's [method fly] for this tick, or null for the script's: a trace with a script of its own keeps its own rays.
# hot-script: binds the native flight, once a tick with a flag in the air
static func _native_flight(trace) -> Object:
	if FcSideLoops.objectives == 0 or trace.get_script() != FcGlassTrace:
		return null
	return trace.flag_flight(PackedFloat64Array([GRAVITY, FRICTION, BOUNCE, RADIUS, BODY_UP]))


## Flights [method step] had from GameSpice Sim, for a suite to check that it ran.
static var flown := 0


## One step of a flag's foot at [param at] with [param vel]: [new at, new velocity, at rest].
static func fly(trace, at: Vector3, vel: Vector3, delta: float) -> Array:
	vel.y -= GRAVITY * delta
	var flat := Vector3(vel.x, 0.0, vel.z) * delta
	if flat.length() > 0.0001:
		var dir := flat.normalized()
		var wall: GSHitbox.Hit = trace._world_ray(at + Vector3.UP * BODY_UP, dir, flat.length() + RADIUS)
		if wall.ok():
			var n := Vector3(wall.normal.x, 0.0, wall.normal.z)
			var side := Vector3(vel.x, 0.0, vel.z)
			side = side.bounce(n.normalized()) * BOUNCE if n.length() > 0.01 else Vector3.ZERO
			vel.x = side.x
			vel.z = side.z
			at += dir * maxf(wall.distance - RADIUS, 0.0)
		else:
			at += flat
	var grounded := false
	var fall := vel.y * delta
	if fall <= 0.0:
		var floor_hit: GSHitbox.Hit = trace._world_ray(at + Vector3.UP * BODY_UP, Vector3.DOWN, BODY_UP - fall + 0.02)
		if floor_hit.ok():
			at.y = floor_hit.point.y
			grounded = true
			vel.y = -vel.y * BOUNCE if vel.y < -6.0 else 0.0
		else:
			at.y += fall
	else:
		var roof: GSHitbox.Hit = trace._world_ray(at + Vector3.UP * BODY_UP, Vector3.UP, fall + 0.2)
		if roof.ok():
			vel.y = 0.0
		else:
			at.y += fall
	var rest := false
	if grounded and vel.y == 0.0:
		var side := Vector3(vel.x, 0.0, vel.z)
		var speed := side.length()
		var left := maxf(speed - FRICTION * delta, 0.0)
		side = side * (left / speed) if speed > 0.0 else Vector3.ZERO
		vel.x = side.x
		vel.z = side.z
		rest = left < 0.05
		if rest:
			vel = Vector3.ZERO
	return [at, vel, rest]


## The server's carry rule and which flags fly, into the ctf wire.
static func write_wire(objectives, wire: Dictionary) -> void:
	var moving := []
	for team: int in objectives.flag_motion:
		if objectives.flag_motion[team] != Vector3.INF:
			moving.append(team)
	wire["fc"] = {"oh": 1 if one_hand else 0, "mv": moving}


## A client takes the carry rule and the flying flags from the wire.
static func read_wire(objectives, wire: Dictionary) -> void:
	var fc: Dictionary = wire.get("fc", {})
	if fc.has("oh"):
		one_hand = int(fc["oh"]) != 0
	objectives.flag_motion.clear()
	for team: Variant in fc.get("mv", []):
		objectives.flag_motion[int(team)] = Vector3.ZERO


## Whether [param team]'s dropped flag is in flight (both ends).
static func flying(game, team: int) -> bool:
	var objectives = game.objectives if game != null else null
	return objectives != null and objectives.flag_motion.has(team) and objectives.flag_motion[team] != Vector3.INF


## Client console: cl_lefthand, kept in the client settings.
static func bind_console(local: GSConsoleLocal, settings) -> void:
	if settings != null:
		left_handed = settings.get_bool(&"lefthand", false)
	local.add_var(&"cl_lefthand", "1 holds your carried flag in the right hand, 0 in the left (the default).",
		func() -> Variant: return 1 if left_handed else 0,
		func(v: Variant) -> Variant:
			left_handed = str(v).strip_edges() != "0"
			if settings != null:
				var _set: Variant = settings.set_value(&"lefthand", left_handed)
			return GSResult.success(1 if left_handed else 0)
	)


static func _trace(game):
	if game == null or game.combat == null or game.combat.trace == null:
		return null
	return game.combat.trace


static func _floor_below(trace, at: Vector3) -> Vector3:
	if trace == null:
		return at
	var hit: GSHitbox.Hit = trace._world_ray(at + Vector3.UP * BODY_UP, Vector3.DOWN, 50.0)
	return Vector3(at.x, hit.point.y, at.z) if hit.ok() else at
