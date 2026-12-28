extends RefCounted
## What a client needs of vehicles while there are none: it makes and frees
## [code]fc_vehicle_client.gd[/code] with [code]game.vehicles[/code], and passes a tick's input through.
## With `fc_vehicles 0` no other vehicle script is loaded.

const FcPaths := preload("fc_paths.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const CLIENT := "res://game/fc_vehicle_client.gd"
const CAMERA := "res://addons/gs_vehicle/client/gs_vehicle_camera.gd"
const NODE := "VehicleView"

## The throttle really held this tick, for the engine sound: the prediction stands still.
static var pedal := 0.0
## The same with its sign: a helicopter pilot's collective.
static var collective := 0.0

static var _ring: Array[Object] = []
static var _at := 0
static var _native: Variant = null
static var _walk: Object = null


static func follow(to: Node) -> void:
	var sync := func() -> void:
		var had: Node = to.get_node_or_null(NODE)
		var wanted: bool = to.game.vehicles != null and ResourceLoader.exists(CAMERA)
		if wanted and had == null:
			var made: Node = (load(FcPaths.rebase(CLIENT)) as GDScript).new()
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
# native-twin: GSSimFcVehicleView.client_tick
static func client_tick(of: Node, tick: int, move: GSFpsCommand) -> void:
	if _walk == null:
		_walk = FcSideLoops.make_native(&"GSSimFcVehicleView", &"client_tick")
	var out: Array = _walk.client_tick(of, tick, move, GSFpsCommand, GSWeaponCommand, Vector2(pedal, collective),
		_ring, _at, _native)
	var held: Vector2 = out[0]
	pedal = held.x
	collective = held.y
	_at = out[1]
	_native = out[2]

