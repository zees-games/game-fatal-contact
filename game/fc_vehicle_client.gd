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
const EXPLOSION := "res://addons/gs_vehicle/runtime/gs_vehicle_explosion.gd"

## Radians the view jumps as the seat's gun fires (GSVehicleCamera.kick).
const CANNON_KICK := 0.035
const GUN_KICK := 0.008


var client = null
## Every vehicle's audio and every rider's body, walked in gs-sim.
var _draw: RefCounted = ClassDB.instantiate(&"GSSimFcVehicleDraw")
var _surfaces: GDScript = null
var _camera: RefCounted = null
var _hud: Control = null
var _textures: GDScript = null
var _audio_script: GDScript = null
var _explosion: GDScript = null
## instance id -> what [code]fc_vehicle_readout.adopt[/code] made of a vehicle; gs-sim adds and drops them.
var _known: Dictionary = {}
## The HUD's dictionary for the seat held, and what it was made for.
var _held: Dictionary = {}
var _held_mark := 0
## The rounds the seat's gun had last frame, and whether this GameSpice Vehicle can jolt the view (2).
var _rounds := 0
var _kicks := false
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
	_draw.setup(_adopt, _boom, Callable(_surfaces, &"surface_of_collider"))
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
	watch(vehicles)
	_draw.frame(vehicles, _known, client.game, client.player, _camera.mode == _camera.THIRD, Follow.pedal, delta)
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


## A vehicle's audio node and texture tier, made as gs-sim first sees it.
func _adopt(vehicle: Object) -> Dictionary:
	return Readout.adopt(client, vehicle, _audio_script, _textures)


## The riders' bodies alone, for a check that draws no frame.
func _show_bodies(vehicles: Object) -> void:
	_draw.bodies(vehicles, client.game, client.player, _camera.mode == _camera.THIRD)
