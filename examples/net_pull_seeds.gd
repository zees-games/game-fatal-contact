extends RefCounted
## Seeded player states for the net pull suites: movement, held net_* values, arsenals and rigs.

const FcPlayerNet := preload("../game/fc_player_net.gd")
const FIELDS: Array[StringName] = [&"net_position", &"net_velocity", &"net_yaw", &"net_pitch", &"net_crouch", &"net_flags",
		&"net_modifiers", &"net_timers2"]


## Sets the declarations to [param wire] ([code][max_speed, velocity_bits, yaw_bits, pitch_bits][/code]; zeros are the defaults).
static func configure(net: FcPlayerNet, config: GSNetConfig, wire: Array) -> void:
	if float(wire[0]) > 0.0:
		config.max_speed = float(wire[0])
		config.velocity_bits = int(wire[1])
		net._velocity_var.bind_config(config)
	else:
		net._velocity_var.bind_config(null)
	net._yaw_var.bit_width = int(wire[2]) if int(wire[2]) > 0 else 16
	net._pitch_var.bit_width = int(wire[3]) if int(wire[3]) > 0 else 16
	net._native_pull.invalidate()


static func movement(state: GSFpsState, rng: RandomNumberGenerator) -> void:
	state.position = Vector3(rng.randf_range(-500.0, 500.0), rng.randf_range(-50.0, 50.0), rng.randf_range(-500.0, 500.0))
	var speed: float = [0.0, 1.0, 12.0, 60.0, 150.0, 400.0][rng.randi_range(0, 5)]
	state.velocity = Vector3(rng.randf_range(-speed, speed), rng.randf_range(-speed, speed), rng.randf_range(-speed, speed))
	var yaws := [rng.randf_range(-720.0, 720.0), rng.randf_range(0.0, 360.0), 0.0, -0.0, 360.0, -180.0, 359.999]
	state.yaw = yaws[rng.randi_range(0, 6)]
	var pitches := [rng.randf_range(-89.0, 89.0), 0.0, -89.0, 89.0]
	state.pitch = pitches[rng.randi_range(0, 3)]
	state.crouch_fraction = rng.randf() if rng.randf() < 0.3 else 0.0
	state.crouch_held = rng.randf() < 0.2
	state.mode = rng.randi_range(0, 2)
	state.slide_time = -1.0 if rng.randf() < 0.8 else rng.randf()
	state.time_since_jump = rng.randf_range(0.0, 3.0)
	state.stamina = rng.randf()
	state.stamina_exhausted = rng.randf() < 0.1


## Held net_* values: unchanged, a sub-quantum step, a step across the nearest code boundary, or far off.
static func held(state: GSFpsState, rng: RandomNumberGenerator, wire: Array) -> Array:
	var speed := float(wire[0]) if float(wire[0]) > 0.0 else 100.0
	var velocity_step := 2.0 * speed / float((1 << (int(wire[1]) if int(wire[1]) > 0 else 12)) - 1)
	var out := [state.position, state.velocity, state.yaw, state.pitch, 0.0, 0, 0, 0]
	var v := state.velocity
	match rng.randi_range(0, 3):
		1:
			v += Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.2, 0.2), 0.0) * velocity_step
		2:
			v.x = (roundf(v.x / velocity_step) + 0.5) * velocity_step + rng.randf_range(-1e-4, 1e-4) * velocity_step
		3:
			v += Vector3(rng.randf_range(-5.0, 5.0), 0.0, rng.randf_range(-5.0, 5.0))
	out[1] = v
	out[2] = held_angle(state.yaw, rng, int(wire[2]) if int(wire[2]) > 0 else 16)
	out[3] = held_angle(state.pitch, rng, int(wire[3]) if int(wire[3]) > 0 else 16)
	return out


static func held_angle(degrees: float, rng: RandomNumberGenerator, bits: int) -> float:
	var step := 360.0 / float((1 << bits) - 1)
	match rng.randi_range(0, 4):
		1:
			return degrees + rng.randf_range(-0.2, 0.2) * step
		2:
			return (roundf(degrees / step) + 0.5) * step + rng.randf_range(-1e-6, 1e-6)
		3:
			return degrees + 360.0 * rng.randi_range(-2, 2) + rng.randf_range(-0.1, 0.1) * step
		4:
			return degrees + rng.randf_range(-30.0, 30.0)
	return degrees


## Seeds the arsenal and rig; returns the wind-up (negative half the time: not winding).
static func weapon(rig: AwWeaponRig, arsenal: GSWeaponArsenal, keys: Array, rng: RandomNumberGenerator) -> float:
	var pick := rng.randi() % 20
	arsenal._current = int(keys[rng.randi() % keys.size()]) if pick < 16 else [30, 40, -2, 99][pick - 16]
	var slot := arsenal.current()
	if slot != null:
		slot.magazine = rng.randi_range(-5, 700)
		slot.fire_mode_index = rng.randi_range(-2, 6)
		var pool := slot.def.ammo_type
		if pool != &"":
			arsenal.ammo().set_cap(pool, 5000)
			arsenal.ammo().set_count(pool, rng.randi_range(0, 3000))
	arsenal._reloading = rng.randi() % 3 == 0
	arsenal._switch_done_tick = 5 if rng.randi() % 4 == 0 else -1
	rig.fire_seq = rng.randi_range(-40, 100)
	rig.fire_kind = rng.randi_range(0, 5)
	# A third on the rounding halves of the 4-bit draw.
	rig.charge_shown = rng.randi_range(-3, 33) / 30.0 if rng.randi() % 3 == 0 else rng.randf_range(-0.5, 1.5)
	match rng.randi() % 4:
		0, 1:
			return -1.0
		2:
			return rng.randi_range(-2, 32) / 30.0
	return rng.randf_range(0.0, 1.3)
