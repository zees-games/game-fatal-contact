extends RefCounted
## People on foot around the vehicles, on the server: the ones a moving vehicle runs over, and the
## bots walking to one by the game's own nav. Running over is gs-vehicle's (`gs_vehicle_run_over.gd`, loaded at run
## time); the walk and the turning of the mounts are gs-sim's.

const Input_ := preload("fc_vehicle_input.gd")
const FcContent := preload("fc_content.gd")
const FcPaths := preload("fc_paths.gd")

const ROOT := "res://addons/gs_vehicle/"
## A bot walking to a vehicle gives up after this many seconds, and leaves vehicles alone for REST.
const WALK_SECONDS := 15.0
const REST_SECONDS := 20.0
## Without a route a bot walks straight at a vehicle this near, metres, and gives up on a farther one.
const STRAIGHT := 15.0
## Somebody just put out of a seat is not run over for this long.
const SPARE_SECONDS := 1.0

## The fc_vehicles.gd node, untyped so this file does not preload the script that preloads it.
var owner = null
var _run_over: RefCounted = null
## The bots on their way to a vehicle: gs-sim's `GSSimFcVehicleFoot` walks them all in one call a tick.
var _foot: Object = ClassDB.instantiate(&"GSSimFcVehicleFoot")
var _turn := 0
var _ids := PackedInt64Array()
var _feet := PackedVector3Array()
## gs-sim's twin of the gather in run_over; null where the library has none.
var _crowd: Object = null
var _crowd_probed := false


func _init(vehicles: Node) -> void:
	owner = vehicles
	_run_over = _made("runtime/gs_vehicle_run_over.gd")
	if _foot != null:
		_foot.route = _route
		_foot.hull_reach = vehicles.ENTER_REACH
		_foot.middle_reach = vehicles.ENTER_RANGE
		_foot.straight = STRAIGHT
	if owner.crew != null:
		owner.crew.path = _route


static func _made(file: String) -> RefCounted:
	return load(ROOT + file).new() if ResourceLoader.exists(ROOT + file) else null


func turn_mounts(mounts: Dictionary, delta: float) -> void:
	if _foot != null:
		_foot.turn(mounts, delta)


func spare(id: int) -> void:
	if _run_over != null:
		_run_over.spare(id, SPARE_SECONDS)


## The game's bot route, or null when this tick's searches are spent. By path: FcBots reaches the
## game's scripts, which preload the vehicles.
func _route(from: Vector3, to: Vector3) -> Variant:
	var world: Object = load(FcPaths.rebase("res://game/fc_bots.gd")).world_for(owner.game)
	var detail: Dictionary = world.route_detail(from, to)
	if detail.get("later", false):
		return null
	# A surf ride or a ladder is not something a plain walk or a vehicle can take.
	for ride: int in detail.rides:
		if ride != -1:
			return PackedVector3Array()
	return detail.points


## One bot a tick decides whether to board; those on the way have their walk overwritten.
func walk_bots(commands: Dictionary) -> void:
	var game = owner.game
	if owner.crew == null or _foot == null or not (game.bot_vehicle_ride or game.bot_vehicle_drive) or game.round_frozen():
		return
	var vehicles: Array = owner.all_vehicles()
	var ids: Array = game.player_ids()
	if ids.is_empty() or vehicles.is_empty():
		return
	_turn = (_turn + 1) % ids.size()
	_choose(ids[_turn], vehicles)
	_foot.rest_ticks = roundi(REST_SECONDS * game.tick_rate)
	_foot.walk(owner, game._players, commands, game.current_tick(), 1.0 / float(game.tick_rate))


func _choose(id: int, vehicles: Array) -> void:
	var game = owner.game
	if not owner.is_bot(id) or owner.seated.has(id) or _foot.busy(id, game.current_tick()):
		return
	var bot = game.player_for(id)
	if bot == null or not bot.is_alive():
		return
	var side: int = game.team_of(id)
	var found: Dictionary = owner.crew.board(bot.position, str(side) if side > 0 else "", vehicles,
		game.bot_vehicle_drive, game.bot_vehicle_ride)
	if not found.is_empty():
		_foot.send(id, found.vehicle.instance_id, found.seat, game.current_tick() + roundi(WALK_SECONDS * game.tick_rate))


## Whoever stands in front of a moving vehicle is hurt, by its driver or, with nobody driving, the world.
# hot-script: one speed a vehicle a tick; people are read only while one is fast.
func run_over(delta: float) -> void:
	if _run_over == null:
		return
	_run_over.advance(delta)
	var fast: Array = _run_over.moving(owner.all_vehicles())
	if fast.is_empty():
		return
	var game = owner.game
	if not _crowd_probed:
		_crowd_probed = true
		_crowd = Input_.native(&"GSSimVehicleCrowd")
	if _crowd == null:
		return
	var pair: Array = _crowd.on_foot(game.players(), owner.seated)
	_ids = pair[0]
	_feet = pair[1]
	for i in int(_run_over.step(fast, _ids, _feet, delta)):
		var vehicle = owner.find(_run_over.hit_vehicles[i])
		var damage := GSDamage.make(String(vehicle.driver()).to_int(), _run_over.hit_ids[i], _run_over.hit_damage[i],
			game.combat.damage_type(FcContent.DAMAGE_WORLD))
		damage.weapon_id = vehicle.def.id
		damage.tick = game.current_tick()
		game.combat.apply_damage(damage)
