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
const FcSideLoops := preload("fc_side_loops.gd")
const EXPLOSION := "res://addons/gs_vehicle/runtime/gs_vehicle_explosion.gd"

## Radians the view jumps as the seat's gun fires (GSVehicleCamera.kick).

var client = null
## The seat view's frame (GSSimFcVehicleView).
var _walk: Object = FcSideLoops.make_native(&"GSSimFcVehicleView", &"frame")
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
	_camera.obstruction = _walk.blocked.bind(client)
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


# native-twin: GSSimFcVehicleView.frame
func _process(delta: float) -> void:
	_walk.frame(self, delta, Follow, Readout, Input_, _camera.THIRD, _camera.FIRST,
		GSWeaponCommand.BUTTON_ALT | FcPlayer.BUTTON_AIM)


## Back on foot: the camera's field of view, the hands and the overlay as they were.
func leave() -> void:
	_walk.leave(self)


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
	# Not while looking out of the dead body's eyes: the flag would outlive the seat.
	if client.player != null and client._death_eyes != null:
		client.player.chase_view = false
