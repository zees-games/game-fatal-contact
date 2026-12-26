extends Node
## The drawn half of the vehicles: the seat keys, the vehicle camera (the one writer of the camera
## besides [code]FcPlayer.present[/code], after it), HUD, engine sound and texture tier.
## Made only while [code]game.vehicles[/code] exists, by [code]fc_vehicle_follow.gd[/code].

const FcBindings := preload("fc_bindings.gd")
const FcEvents := preload("fc_events.gd")
const FcPlayer := preload("fc_player.gd")
const Input_ := preload("fc_vehicle_input.gd")
const Readout := preload("fc_vehicle_readout.gd")
const DIR := "res://addons/gs_vehicle/client/"
const Follow := preload("fc_vehicle_follow.gd")
const Hands := preload("fc_vehicle_hands.gd")
const EXPLOSION := "res://addons/gs_vehicle/runtime/gs_vehicle_explosion.gd"

## Frames between two looks at what a vehicle is standing on (~5 Hz at 60).
const GROUND_EVERY := 12
## Radians the view jumps as the seat's gun fires (GSVehicleCamera.kick).
const CANNON_KICK := 0.035
const GUN_KICK := 0.008
const SOFT: Array[StringName] = [&"dirt", &"grass", &"sand", &"gravel", &"mud", &"snow"]


var client = null
var _ray := PhysicsRayQueryParameters3D.new()
var _surfaces: GDScript = null
var _camera: RefCounted = null
var _hud: Control = null
var _textures: GDScript = null
var _audio_script: GDScript = null
var _explosion: GDScript = null
## instance id -> {audio, guns, boom, horn, seen, at, alive}
var _known: Dictionary = {}
## The HUD's dictionary for the seat held, and what it was made for.
var _held: Dictionary = {}
var _held_mark := 0
## The rounds the seat's gun had last frame, and whether this GameSpice Vehicle can jolt the view (2).
var _rounds := 0
var _kicks := false
## player ids whose body this node hid or showed.
var _bodies: Dictionary = {}
## Player id -> [Hands], for the gunners of mounted guns that are drawn.
var _hands: Dictionary = {}
var _inside := 0
var _lever := 0.0
var _fov := 0.0


func _ready() -> void:
	process_priority = 100
	_camera = load(DIR + "gs_vehicle_camera.gd").new()
	_camera.obstruction = _blocked
	_kicks = _camera.has_method(&"kick")
	_textures = load(DIR + "gs_vehicle_textures.gd")
	_audio_script = load(DIR + "gs_vehicle_audio.gd")
	_surfaces = load("res://addons/gs_audio/runtime/gs_audio_footsteps.gd")
	if ResourceLoader.exists(EXPLOSION):
		_explosion = load(EXPLOSION)
	var layer := CanvasLayer.new()
	# Under the game's HUD, above the world: the tank sight's black surround must not cover health and ammo.
	layer.layer = -1
	add_child(layer)
	_hud = load(DIR + "gs_vehicle_hud.gd").new()
	layer.add_child(_hud)
	_hud.show_state({})


func _blocked(from: Vector3, to: Vector3) -> Variant:
	var space: PhysicsDirectSpaceState3D = client.player.camera.get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
	return hit.get("position")


# hot-script: one dictionary lookup
func _seat() -> Dictionary:
	if client.player == null or client.game.vehicles == null or not client.player.is_alive():
		return {}
	return client.game.vehicles.seated.get(client.player.player_id, {})


func _unhandled_input(event: InputEvent) -> void:
	if client.player == null or not event.is_pressed() or event.is_echo():
		return
	if client.presentation != null and client.presentation.swallows_input() or client._menu_open():
		return
	if client._is(event, FcBindings.VEHICLE):
		_ask(0)
	elif client._is(event, FcBindings.VEHICLE_SEAT) and not _seat().is_empty():
		_ask(1)
	elif client._is(event, FcBindings.VEHICLE_HORN) and not _seat().is_empty():
		_ask(2)
	elif client._is(event, FcBindings.VIEW) and not _seat().is_empty():
		_camera.toggle()
		get_viewport().set_input_as_handled()


func _ask(action: int) -> void:
	if client._offline:
		client.game.vehicles.ask(client.player.player_id, action)
	elif client.bridge != null:
		client.bridge.send_request(FcEvents.Ask.VEHICLE, PackedByteArray([action]))


# hot-script: client glue, engine camera and node calls, nothing to compute
func _process(delta: float) -> void:
	var vehicles = client.game.vehicles
	if vehicles == null:
		return
	_dress(vehicles, delta)
	_show_bodies(vehicles)
	var held := _seat()
	var vehicle: Object = vehicles.find(held.vehicle) if not held.is_empty() else null
	# The dead look out of their own eyes, seat or no seat.
	if vehicle == null or vehicle.node == null or client.player.camera == null or client._death_eyes != null:
		leave()
		return
	var camera: Camera3D = client.player.camera
	var sampler: GSFpsSampler = client._sampler
	if _inside != vehicle.instance_id:
		leave()
		_inside = vehicle.instance_id
		_lever = 0.0
		_fov = camera.fov
		if sampler != null:
			var taken: Object = vehicle.def.get_seat(held.seat)
			var faces := float(taken.meta.get("facing_deg", 0.0)) if taken != null else 0.0
			sampler.look_at_angles(rad_to_deg(vehicle.node.global_basis.get_euler().y) + faces, 0.0)
	var mark: int = hash(held.seat) ^ vehicle.occupants.hash() ^ vehicle.instance_id
	if _held.is_empty() or mark != _held_mark:
		_held_mark = mark
		_held = Readout.seat_state(client.game, vehicle, held.seat)
		_rounds = 0
	# A pilot's look is a stick, not a heading: put it back before it reaches the sampler's pitch clamp, past which a
	# pull reports no movement. The jump is over JET_JUMP_DEG, so the authority does not read it as a push.
	var sat: Object = vehicle.def.get_seat(held.seat)
	# Only the pilot's look is a stick: a gunner in the same craft looks about.
	var flying: bool = Input_.flies(vehicle) and sat != null and sat.drives
	if sampler != null and flying and absf(sampler.pitch) > 60.0:
		sampler.look_at_angles(sampler.yaw, 0.0)
	var yaw := deg_to_rad(sampler.yaw) if sampler != null else 0.0
	var pitch := deg_to_rad(sampler.pitch) if sampler != null else 0.0
	_camera.zoomed = client._fire.buttons & (GSWeaponCommand.BUTTON_ALT | FcPlayer.BUTTON_AIM) != 0 and _held.gun_count < 2
	var view: Dictionary = _camera.view(vehicle.def, vehicle.node, held.seat, yaw, pitch, delta, flying)
	camera.global_transform = view.transform
	camera.fov = view.fov
	_held.optic = view.mode == _camera.FIRST and sat != null and bool(sat.meta.get("optic", false))
	if client.view_model != null:
		client.view_model.visible = false
	_update(vehicles, vehicle, yaw, camera)
	vehicles.watch_sky()
	if vehicles.leaving(vehicle):
		_held.warning = "LEAVING THE COMBAT AREA - TURN BACK"
	else:
		_held.erase("warning")
	if _held.flies:
		_held.altitude = vehicles.height_above(vehicle)
	if flying:
		_held.collective = _throttle(vehicle, delta)
		if vehicle.def.id == &"heli":
			_held.heading = fposmod(-rad_to_deg(vehicle.node.global_basis.get_euler().y), 360.0)
	_hud.show_state(_held)


## Back on foot: the camera's field of view, the hands and the overlay as they were.
# hot-script: puts three engine properties back once, on leaving a seat
func leave() -> void:
	_held.clear()
	_hud.show_state(_held)
	if _inside == 0:
		return
	_inside = 0
	if client.player != null and client.player.camera != null:
		client.player.camera.fov = _fov
	if client.view_model != null:
		client.view_model.visible = true


## The pilot's throttle box, 0..1. A helicopter's collective: half holds the height. A jet's lever stays where it is
## put; a mirror does not fly its own, so it is worked out from what was held, at the chassis's own rate.
# hot-script: a few floats for the one local pilot
func _throttle(vehicle: Object, delta: float) -> float:
	if vehicle.def.id == &"heli":
		return (Follow.collective + 1.0) * 0.5
	var chassis: Object = vehicle.chassis
	if client._offline and chassis != null and chassis.has_method(&"lever"):
		return chassis.lever()
	var rate: Variant = chassis.get(&"lever_rate") if chassis != null else null
	_lever = clampf(_lever + Follow.collective * (float(rate) if rate != null else 0.6) * delta, 0.0, 1.0)
	return _lever


# hot-script: one getter, client only
static func _speed(vehicle: Object) -> float:
	return float(vehicle.meta["speed"]) if vehicle.meta.has("speed") else vehicle.speed()


## The numbers that move, into the HUD's dictionary.
# native-twin: GSSimVehicleRider.hud
# hot-script: copies a few values into the HUD dictionary, HUD stays script
func _update(vehicles: Object, vehicle: Object, view_yaw: float, camera: Camera3D) -> void:
	Input_.probe_rider()
	var frame: Object = Input_.rider_frame
	if frame != null:
		_update_native(frame, vehicles, vehicle, view_yaw, camera)
		return
	var turn: Vector3 = vehicle.node.global_basis.get_euler()
	_held.health = vehicle.health / maxf(vehicle.def.max_health, 1.0)
	_held.hull_yaw = turn.y
	_held.turret_yaw = turn.y
	_held.view_yaw = view_yaw
	_held.speed = _speed(vehicle)
	_held.altitude = vehicle.node.global_position.y
	_held.pitch = turn.x
	_held.roll = turn.z
	_held.erase("gun_mark")
	var mounts: Object = vehicles.mounts.get(vehicle.instance_id)
	if _held.gun == &"" or mounts == null:
		return
	var rounds: int = mounts.ammo(_held.gun)
	_jolt(rounds)
	_held.ammo = rounds
	_held.reload = 1.0 if mounts.is_reloading(_held.gun) else 0.0
	_held.turret_yaw = turn.y + mounts.aim(_held.gun).x
	var muzzle: Transform3D = mounts.muzzle_transform(_held.gun)
	var far := muzzle.origin - muzzle.basis.z * 200.0
	if not camera.is_position_behind(far):
		_held.gun_mark = camera.unproject_position(far)


# hot-script: hands the numbers to the native, HUD stays script
func _update_native(frame: Object, vehicles: Object, vehicle: Object, view_yaw: float, camera: Camera3D) -> void:
	frame.hud(_held, vehicle.node, vehicle.health, vehicle.def.max_health, view_yaw, _speed(vehicle))
	var gun: StringName = _held.gun
	if gun == &"":
		return
	var mounts: Object = vehicles.mounts.get(vehicle.instance_id)
	if mounts == null:
		return
	var rounds: int = mounts.ammo(gun)
	_jolt(rounds)
	frame.hud_gun(_held, camera, mounts.muzzle_transform(gun), mounts.aim(gun).x, rounds, mounts.is_reloading(gun))


## The view jumps when the seat's gun has fewer rounds than last frame.
# hot-script: one comparison a frame, a call only on a shot
func _jolt(rounds: int) -> void:
	if _kicks and rounds < _rounds:
		_camera.kick(CANNON_KICK if _held.gun == &"cannon" else GUN_KICK)
	_rounds = rounds


## Every vehicle's sound and texture tier, one record per vehicle in the world.
# hot-script: engine audio calls, client only, nothing to compute
func _dress(vehicles: Object, delta: float) -> void:
	watch(vehicles)
	var frame := Engine.get_process_frames()
	var count := 0
	var mine := _seat()
	for vehicle: Object in vehicles.all_vehicles():
		if vehicle.node == null:
			continue
		var record: Variant = _known.get(vehicle.instance_id)
		if record == null or not is_instance_valid(record.audio):
			record = Readout.adopt(client, vehicle, _audio_script, _textures)
			_known[vehicle.instance_id] = record
		record.seen = frame
		# A mirror has no `destroyed` signal: the wire says whether it was wrecked or taken back by its pad.
		if vehicle.alive:
			record.at = vehicle.node.global_position
		elif vehicles.spawner == null and record.get("alive", false) and vehicle.meta.get("wrecked", true):
			_boom(record.at, record.boom)
		record.alive = vehicle.alive
		count += 1
		_sound(vehicles, vehicle, record, mine, frame, delta)
	if _known.size() == count:
		return
	for id: int in _known.keys():
		if _known[id].seen != frame:
			_known.erase(id)


## What one vehicle is doing, told to its audio node.
# hot-script: engine audio calls, client only, nothing to compute
func _sound(vehicles: Object, vehicle: Object, record: Dictionary, my_seat: Dictionary, frame: int, delta: float) -> void:
	var audio: Node3D = record.audio
	var mine: bool = my_seat.get("vehicle", 0) == vehicle.instance_id
	var driving: bool = mine and my_seat.get("seat", &"") == record.driver_seat
	audio.update(_speed(vehicle), Follow.pedal if driving else 0.0, vehicle.alive and not vehicle.occupants.is_empty(), delta)
	# Doors and per-gun recoil: an older GameSpice Vehicle has neither these nor the calls below.
	if audio.has_method(&"crew"):
		audio.crew(vehicle.occupants)
	if not audio.has_method(&"observe_ammo"):
		return
	audio.set_occupants(vehicle.occupants.size())
	audio.set_health(vehicle.health)
	audio.set_interior(mine and _camera.mode != _camera.THIRD and vehicles.closed_of(vehicle.def))
	if (frame + vehicle.instance_id) % GROUND_EVERY == 0:
		audio.set_ground(_ground(vehicles, vehicle.node))
	var horn: int = vehicle.meta.get("horn", 0)
	if horn != record.horn:
		record.horn = horn
		audio.play("horn")
	var mounts: Object = vehicles.mounts.get(vehicle.instance_id)
	if mounts == null:
		return
	for gun: StringName in record.guns:
		audio.observe_ammo(gun, mounts.ammo(gun))


## Water, a road, soft ground, or nothing: what the tyres, tracks and hull are heard on.
# hot-script: one ray a vehicle a few times a second, client only
func _ground(vehicles: Object, node: Node3D) -> StringName:
	var at := node.global_position
	var water: float = vehicles.water_surface(at.x, at.z)
	if not is_nan(water) and at.y < water + 1.5:
		return &"water"
	_ray.from = at + Vector3.UP
	_ray.to = at + Vector3.DOWN * 2.5
	if node is CollisionObject3D:
		_ray.exclude = [node.get_rid()]
	var hit := node.get_world_3d().direct_space_state.intersect_ray(_ray)
	if hit.is_empty():
		return &""
	var surface: StringName = _surfaces.surface_of_collider(hit.collider, hit.shape)
	return &"dirt" if surface in SOFT else &"road"


## A destroyed vehicle goes up where it stood; the spawner frees its node at once.
# hot-script: client only, one is_connected test a frame to follow a rebuilt spawner
func watch(vehicles: Object) -> void:
	if vehicles.spawner != null and not vehicles.spawner.destroyed.is_connected(_on_destroyed):
		vehicles.spawner.destroyed.connect(_on_destroyed)


func _on_destroyed(vehicle: Object, _by: StringName) -> void:
	if vehicle.node != null:
		_boom(vehicle.node.global_position, _known.get(vehicle.instance_id, {}).get("boom"))


# hot-script: runs once per destroyed vehicle, client effect only
func _boom(at: Vector3, sound: AudioStream) -> void:
	if _explosion != null:
		if sound == null:
			_explosion.spawn(self, at, 1.5)
		else:
			_explosion.spawn(self, at, 1.5, sound)


## A rider inside a closed hull is not drawn.
# hot-script: node visibility flags, client only
func _show_bodies(vehicles: Object) -> void:
	for id: int in vehicles.seated:
		var player = client.game.player_for(id)
		if player == null or player.body_mesh == null:
			continue
		var held: Dictionary = vehicles.seated[id]
		var vehicle: Object = vehicles.find(held.vehicle)
		if vehicle == null:
			continue
		var shown: bool = not vehicles.closed_of(vehicle.def)
		if player == client.player:
			shown = shown and _camera.mode == _camera.THIRD
		# A dead rider's body is the ragdoll's to hide: showing it here leaves a corpse sitting in the seat.
		_bodies[id] = true
		if not player.is_alive():
			continue
		player.body_mesh.visible = shown
		if shown:
			_pose_rider(id, player, vehicle, held.seat)
	for id: int in _bodies.keys():
		if vehicles.seated.has(id):
			continue
		var player = client.game.player_for(id)
		if player != null and player.body_mesh != null:
			player.set_riding(&"")
			player.body_mesh.position = Vector3.ZERO
			# Held until the respawn: with no ragdoll, nothing else would show a body hidden in a closed hull.
			if not player.is_alive():
				continue
			player.body_mesh.visible = player != client.player or player.third_person
		_bodies.erase(id)
		_hands.erase(id)


## Puts a seen rider on the seat in its pose. Runs after the player has drawn itself (process priority), so this placement is the one on screen.
# hot-script: transform writes on seated bodies, client only
func _pose_rider(id: int, player: Object, vehicle: Object, seat_id: StringName) -> void:
	var seat: Object = vehicle.def.get_seat(seat_id)
	if seat == null or vehicle.node == null:
		return
	var pose: StringName = Input_.seat_pose(seat)
	player.set_riding(pose)
	var frame: Object = Input_.rider_frame
	var drop := 0.0
	if pose != &"stand" and player.figure != null:
		drop = player.figure.seat_height()
	var facing := float(seat.meta.get("facing_deg", 0.0))
	var gun: Hands = null
	if seat.may_fire and not seat.drives and player.figure != null:
		gun = _hands.get(id)
		if gun == null or not gun.fits(player.figure, vehicle, seat_id):
			gun = Hands.new(player.figure, vehicle, seat)
			_hands[id] = gun
		# A stander's seat hangs from the gun ring: the body turns round with it.
		if pose == &"stand" and gun.ring != null:
			facing += rad_to_deg((vehicle.node.global_basis.orthonormalized().inverse() * gun.ring.global_basis.orthonormalized()).get_euler().y)
		elif pose != &"stand" and gun.swivel != null:
			# A sitter swivels on the stool.
			facing += rad_to_deg(gun.swivel.rotation.y - gun.centre)
	if frame != null:
		frame.seated(player.body_mesh, vehicle.node, seat.attach_path, seat.seat_offset, drop, facing)
	else:
		var hull: Basis = vehicle.node.global_basis.orthonormalized()
		player.body_mesh.global_basis = hull * Basis(Vector3.UP, deg_to_rad(facing))
		player.body_mesh.global_position = Input_.seat_position(vehicle, seat_id) - hull.y * drop
	if gun != null:
		gun.hold()
