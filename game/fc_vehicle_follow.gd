extends RefCounted
## What a client needs of vehicles while there are none: it makes and frees
## [code]fc_vehicle_client.gd[/code] with [code]game.vehicles[/code], and passes a tick's input through.
## With `fc_vehicles 0` no other vehicle script is loaded.

const FcPaths := preload("fc_paths.gd")
const CLIENT := "res://game/fc_vehicle_client.gd"
const CAMERA := "res://addons/gs_vehicle/client/gs_vehicle_camera.gd"
const NODE := "VehicleView"

## The throttle really held this tick, for the engine sound: the prediction stands still.
static var pedal := 0.0
## The same with its sign: a helicopter pilot's collective.
static var collective := 0.0

const RING := 256

static var _ring: Array = []
static var _at := 0
static var _native: Object = null
static var _probed := false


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
# hot-script: two neutral commands or a pass-through, nothing to compute
static func client_tick(of: Node, tick: int, move: GSFpsCommand) -> void:
	var vehicles = of.game.vehicles
	if vehicles == null or of.player == null or not vehicles.seated.has(of.player.player_id):
		of.bridge.client_tick(tick, move, of._fire)
		return
	pedal = absf(move.move.y)
	collective = clampf(move.move.y, -1.0, 1.0)
	# The bridge keeps both commands in the input history it replays, so they come from a ring longer than that
	# history: by the time one is rewritten its tick has been dropped.
	var net: Object = of.bridge.net
	var size: int = RING if net == null else maxi(RING, net.config.input_history_ticks * 2)
	while _ring.size() < size:
		_ring.append([GSFpsCommand.new(), GSWeaponCommand.new()])
	_at = (_at + 1) % size
	var quiet: GSFpsCommand = _ring[_at][0]
	var fire: GSWeaponCommand = _ring[_at][1]
	_quiet_into(move, quiet, of._fire, fire)
	of.bridge.client_tick(tick, quiet, fire)


## Its own probe: with `fc_vehicles 0` this is the only vehicle script loaded, and it must stay so.
# native-twin: GSSimVehicleRider.still
static func _quiet_into(move: GSFpsCommand, quiet: GSFpsCommand, held_fire: GSWeaponCommand, fire: GSWeaponCommand) -> void:
	if not _probed:
		_probed = true
		var made: Object = ClassDB.instantiate(&"GSSimVehicleRider") if ClassDB.class_exists(&"GSSimVehicleRider") else null
		_native = made if made != null and made.has_method(&"still") else null
	if _native != null:
		_native.still(move, quiet, held_fire, fire)
		return
	quiet.move = Vector2.ZERO
	quiet.yaw = move.yaw
	quiet.pitch = move.pitch
	quiet.buttons = 0
	fire.buttons = 0
	fire.slot = held_fire.slot
	fire.yaw = held_fire.yaw
	fire.pitch = held_fire.pitch
