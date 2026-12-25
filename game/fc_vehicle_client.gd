extends Node
## The drawn half of the vehicles: the seat keys, the vehicle camera (the one writer of the camera
## besides [code]FcPlayer.present[/code], after it), HUD, engine sound and texture tier.
## Made only while [code]game.vehicles[/code] exists.

const FcBindings := preload("fc_bindings.gd")
const FcEvents := preload("fc_events.gd")
const FcPlayer := preload("fc_player.gd")
const Input_ := preload("fc_vehicle_input.gd")
const Readout := preload("fc_vehicle_readout.gd")
const DIR := "res://addons/gs_vehicle/client/"
const NODE := "VehicleView"
const EXPLOSION := "res://addons/gs_vehicle/runtime/gs_vehicle_explosion.gd"

var client = null
var _camera: RefCounted = null
var _hud: Control = null
var _textures: GDScript = null
var _audio_script: GDScript = null
var _explosion: GDScript = null
## instance id -> {audio, ammo, guns, seen}
var _known: Dictionary = {}
## The HUD's dictionary for the seat held, and what it was made for.
var _held: Dictionary = {}
var _held_mark := 0
## player ids whose body this node hid or showed.
var _bodies: Dictionary = {}
var _inside := 0
var _fov := 0.0


static func follow(to: Node) -> void:
	var sync := func() -> void:
		var had: Node = to.get_node_or_null(NODE)
		var wanted: bool = to.game.vehicles != null and ResourceLoader.exists(DIR + "gs_vehicle_camera.gd")
		if wanted and had == null:
			var made: Node = to.FcVehicleClient.new()
			made.name = NODE
			made.client = to
			to.add_child(made)
		elif not wanted and had != null:
			had.leave()
			to.remove_child(had)
			had.queue_free()
	to.game.vehicles_changed.connect(sync)
	sync.call()


## The client's own prediction of one tick: somebody in a seat predicts standing still, the
## server is still sent what was really pressed.
# hot-script: two neutral commands or a pass-through, nothing to compute
static func client_tick(of: Node, tick: int, move: GSFpsCommand) -> void:
	var vehicles = of.game.vehicles
	if vehicles == null or of.player == null or not vehicles.seated.has(of.player.player_id):
		of.bridge.client_tick(tick, move, of._fire)
		return
	var quiet := move.duplicate_command()
	quiet.move = Vector2.ZERO
	quiet.buttons = 0
	var fire := GSWeaponCommand.new()
	fire.slot = of._fire.slot
	fire.yaw = of._fire.yaw
	fire.pitch = of._fire.pitch
	of.bridge.client_tick(tick, quiet, fire)


func _ready() -> void:
	process_priority = 100
	_camera = load(DIR + "gs_vehicle_camera.gd").new()
	_camera.obstruction = _blocked
	_textures = load(DIR + "gs_vehicle_textures.gd")
	_audio_script = load(DIR + "gs_vehicle_audio.gd")
	if ResourceLoader.exists(EXPLOSION):
		_explosion = load(EXPLOSION)
	var layer := CanvasLayer.new()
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
	if vehicle == null or vehicle.node == null or client.player.camera == null:
		leave()
		return
	var camera: Camera3D = client.player.camera
	var sampler: GSFpsSampler = client._sampler
	if _inside != vehicle.instance_id:
		leave()
		_inside = vehicle.instance_id
		_fov = camera.fov
		if sampler != null:
			sampler.look_at_angles(rad_to_deg(vehicle.node.global_basis.get_euler().y), 0.0)
	var mark: int = hash(held.seat) ^ vehicle.occupants.hash() ^ vehicle.instance_id
	if _held.is_empty() or mark != _held_mark:
		_held_mark = mark
		_held = Readout.seat_state(client.game, vehicle, held.seat)
	# A pilot's look is a stick, not a heading: put it back before it reaches the sampler's pitch clamp, past which a
	# pull reports no movement. The jump is over JET_JUMP_DEG, so the authority does not read it as a push.
	if sampler != null and Input_.flies(vehicle) and absf(sampler.pitch) > 60.0:
		sampler.look_at_angles(sampler.yaw, 0.0)
	var yaw := deg_to_rad(sampler.yaw) if sampler != null else 0.0
	var pitch := deg_to_rad(sampler.pitch) if sampler != null else 0.0
	_camera.zoomed = client._fire.buttons & (GSWeaponCommand.BUTTON_ALT | FcPlayer.BUTTON_AIM) != 0 and _held.gun_count < 2
	var view: Dictionary = _camera.view(vehicle.def, vehicle.node, held.seat, yaw, pitch, delta, Input_.flies(vehicle))
	camera.global_transform = view.transform
	camera.fov = view.fov
	var sat: Object = vehicle.def.get_seat(held.seat)
	_held.optic = view.mode == _camera.FIRST and sat != null and bool(sat.meta.get("optic", false))
	if client.view_model != null:
		client.view_model.visible = false
	_update(vehicles, vehicle, yaw, camera)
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


# hot-script: one getter, client only
static func _speed(vehicle: Object) -> float:
	return float(vehicle.meta["speed"]) if vehicle.meta.has("speed") else vehicle.speed()


## The numbers that move, into the HUD's dictionary.
# hot-script: copies a few values into the HUD dictionary, HUD stays script
func _update(vehicles: Object, vehicle: Object, view_yaw: float, camera: Camera3D) -> void:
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
	_held.ammo = mounts.ammo(_held.gun)
	_held.reload = 1.0 if mounts.is_reloading(_held.gun) else 0.0
	_held.turret_yaw = turn.y + mounts.aim(_held.gun).x
	var muzzle: Transform3D = mounts.muzzle_transform(_held.gun)
	var far := muzzle.origin - muzzle.basis.z * 200.0
	if not camera.is_position_behind(far):
		_held.gun_mark = camera.unproject_position(far)


## Engine sound, gun reports and the texture tier, one record per vehicle in the world.
# hot-script: engine audio calls, client only, nothing to compute
func _dress(vehicles: Object, delta: float) -> void:
	watch(vehicles)
	var frame := Engine.get_process_frames()
	var count := 0
	for vehicle: Object in vehicles.all_vehicles():
		if vehicle.node == null:
			continue
		var record: Variant = _known.get(vehicle.instance_id)
		if record == null or not is_instance_valid(record.audio):
			record = Readout.adopt(client, vehicle, _audio_script, _textures)
			_known[vehicle.instance_id] = record
		record.seen = frame
		# A mirror's wreck is only ever "no longer there": the authority says it by signal.
		if vehicle.alive:
			record.at = vehicle.node.global_position
		elif vehicles.spawner == null and record.get("alive", false):
			_boom(record.at)
		record.alive = vehicle.alive
		count += 1
		record.audio.update(_speed(vehicle), 0.0, vehicle.alive and not vehicle.occupants.is_empty(), delta)
		# Doors and per-gun recoil: an older GameSpice Vehicle has neither.
		if record.audio.has_method(&"crew"):
			record.audio.crew(vehicle.occupants)
		var mounts: Object = vehicles.mounts.get(vehicle.instance_id)
		if mounts == null:
			continue
		var rounds := 0
		for gun: StringName in record.guns:
			rounds += maxi(mounts.ammo(gun), 0)
			if record.audio.has_method(&"ammo"):
				record.audio.ammo(gun, mounts.ammo(gun))
		if rounds < record.ammo:
			record.audio.play("fire")
		record.ammo = rounds
	if _known.size() == count:
		return
	for id: int in _known.keys():
		if _known[id].seen != frame:
			_known.erase(id)


## A destroyed vehicle goes up where it stood; the spawner frees its node at once.
# hot-script: client only, one is_connected test a frame to follow a rebuilt spawner
func watch(vehicles: Object) -> void:
	if vehicles.spawner != null and not vehicles.spawner.destroyed.is_connected(_on_destroyed):
		vehicles.spawner.destroyed.connect(_on_destroyed)


func _on_destroyed(vehicle: Object, _by: StringName) -> void:
	if vehicle.node != null:
		_boom(vehicle.node.global_position)


# hot-script: runs once per destroyed vehicle, client effect only
func _boom(at: Vector3) -> void:
	if _explosion != null:
		_explosion.spawn(self, at, 1.5)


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
		player.body_mesh.visible = shown
		_bodies[id] = true
		if shown:
			_pose_rider(player, vehicle, held.seat)
	for id: int in _bodies.keys():
		if vehicles.seated.has(id):
			continue
		_bodies.erase(id)
		var player = client.game.player_for(id)
		if player != null and player.body_mesh != null:
			player.set_riding(&"")
			player.body_mesh.position = Vector3.ZERO
			player.body_mesh.visible = player != client.player or player.third_person


## Puts a seen rider on the seat in its pose. Runs after the player has drawn itself (process priority), so this placement is the one on screen.
# hot-script: transform writes on seated bodies, client only
func _pose_rider(player: Object, vehicle: Object, seat_id: StringName) -> void:
	var seat: Object = vehicle.def.get_seat(seat_id)
	if seat == null or vehicle.node == null:
		return
	var pose: StringName = seat.meta.get("pose", &"drive" if seat.drives else (&"stand" if seat.may_fire else &"sit"))
	player.set_riding(pose)
	var hull: Basis = vehicle.node.global_basis.orthonormalized()
	# A sitting figure's origin goes under the seat by its hip height; a standing gunner's marker is where the feet go.
	var drop := 0.0
	if pose != &"stand" and player.figure != null:
		drop = player.figure.seat_height()
	player.body_mesh.global_basis = hull
	player.body_mesh.global_position = Input_.seat_position(vehicle, seat_id) - hull.y * drop
