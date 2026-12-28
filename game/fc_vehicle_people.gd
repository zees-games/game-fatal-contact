extends RefCounted
## People on foot around the vehicles, on the server: the ones a moving vehicle runs over, and the
## bots walking to one by the game's own nav. Running over is gs-vehicle's (`gs_vehicle_run_over.gd`, loaded at run
## time); the walk and the turning of the mounts are gs-sim's.

const FcContent := preload("fc_content.gd")
const FcPaths := preload("fc_paths.gd")

const ROOT := "res://addons/gs_vehicle/"
## Without a route a bot walks straight at a vehicle this near, metres, and gives up on a farther one.
const STRAIGHT := 15.0
## Somebody just put out of a seat is not run over for this long.
const SPARE_SECONDS := 1.0

## The fc_vehicles.gd node, untyped so this file does not preload the script that preloads it.
var owner = null
var _run_over: RefCounted = null
## The bots on their way to a vehicle: gs-sim's `GSSimFcVehicleFoot` walks them all in one call a tick.
var _turn := 0
var _foot: Object = ClassDB.instantiate(&"GSSimFcVehicleFoot")
## gs-sim's twin of the gather in run_over; null where the library has none.
var _crowd: Object = null
var _crowd_probed := false


func _init(vehicles: Node) -> void:
	owner = vehicles
	_run_over = _made("runtime/gs_vehicle_run_over.gd")
	if _foot != null:
		_foot.route = owner._walk.route.bind(owner, load(FcPaths.rebase("res://game/fc_bots.gd")))
		_foot.hull_reach = vehicles.ENTER_REACH
		_foot.middle_reach = vehicles.ENTER_RANGE
		_foot.straight = STRAIGHT
	if owner.crew != null:
		owner.crew.path = owner._walk.route.bind(owner, load(FcPaths.rebase("res://game/fc_bots.gd")))


static func _made(file: String) -> RefCounted:
	return load(ROOT + file).new() if ResourceLoader.exists(ROOT + file) else null


# native-twin: GSSimFcVehicleFoot.turn
func turn_mounts(mounts: Dictionary, delta: float) -> void:
	if _foot != null:
		_foot.turn(mounts, delta)


func spare(id: int) -> void:
	if _run_over != null:
		_run_over.spare(id, SPARE_SECONDS)


## Whoever stands in front of a moving vehicle is hurt, by its driver or, with nobody driving, the world.
func run_over(delta: float) -> void:
	owner._walk.run_over(self, delta, GSDamage, FcContent.DAMAGE_WORLD)
