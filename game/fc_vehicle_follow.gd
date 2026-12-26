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
	var quiet := move.duplicate_command()
	quiet.move = Vector2.ZERO
	quiet.buttons = 0
	var fire := GSWeaponCommand.new()
	fire.slot = of._fire.slot
	fire.yaw = of._fire.yaw
	fire.pitch = of._fire.pitch
	of.bridge.client_tick(tick, quiet, fire)
