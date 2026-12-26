extends RefCounted
## People on foot around the vehicles, on the server: the ones a moving vehicle runs over, and the
## bots walking to one by the game's own nav. The rules are gs-vehicle's (`gs_vehicle_run_over.gd`,
## `gs_vehicle_walker.gd`), loaded at run time; an older addon has neither and bots walk straight.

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
var _walker: RefCounted = null
## Bot id -> [vehicle instance id, seat id, tick to give up at].
var _walking: Dictionary[int, Array] = {}
## Bot id -> the tick it may look for a vehicle again.
var _rest: Dictionary[int, int] = {}
var _turn := 0
var _no_way := false
var _ids := PackedInt64Array()
var _feet := PackedVector3Array()
## gs-sim's twin of the gather in run_over; null where the library has none.
var _crowd: Object = null
var _crowd_probed := false


func _init(vehicles: Node) -> void:
	owner = vehicles
	_run_over = _made("runtime/gs_vehicle_run_over.gd")
	_walker = _made("crew/gs_vehicle_walker.gd")
	if _walker != null:
		_walker.path = _walk_route
		if owner.crew != null:
			owner.crew.path = _drive_route


static func _made(file: String) -> RefCounted:
	return load(ROOT + file).new() if ResourceLoader.exists(ROOT + file) else null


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


func _walk_route(from: Vector3, to: Vector3) -> Variant:
	var found: Variant = _route(from, to)
	_no_way = found is PackedVector3Array and found.is_empty()
	return found


func _drive_route(from: Vector3, to: Vector3) -> Variant:
	return _route(from, to)


## One bot a tick decides whether to board; those on the way have their walk overwritten.
# hot-script: only bots on their way to a vehicle, and one that may choose one.
func walk_bots(commands: Dictionary) -> void:
	var game = owner.game
	if owner.crew == null or not (game.bot_vehicle_ride or game.bot_vehicle_drive) or game.round_frozen():
		return
	var vehicles: Array = owner.all_vehicles()
	var ids: Array = game.player_ids()
	if ids.is_empty() or vehicles.is_empty():
		return
	_turn = (_turn + 1) % ids.size()
	_choose(ids[_turn], vehicles)
	for id: int in _walking.keys():
		_walk(id, commands)


func _choose(id: int, vehicles: Array) -> void:
	var game = owner.game
	if not owner.is_bot(id) or owner.seated.has(id) or _walking.has(id) or game.current_tick() < _rest.get(id, 0):
		return
	var bot = game.player_for(id)
	if bot == null or not bot.is_alive():
		return
	var side: int = game.team_of(id)
	var found: Dictionary = owner.crew.board(bot.position, str(side) if side > 0 else "", vehicles,
		game.bot_vehicle_drive, game.bot_vehicle_ride)
	if not found.is_empty():
		_walking[id] = [found.vehicle.instance_id, found.seat, game.current_tick() + roundi(WALK_SECONDS * game.tick_rate)]


func _walk(id: int, commands: Dictionary) -> void:
	var game = owner.game
	var walk := _walking[id]
	var player = game.player_for(id)
	var vehicle = owner.find(walk[0])
	if player == null or not player.is_alive() or vehicle == null or not vehicle.is_alive() or vehicle.is_seat_taken(walk[1]):
		_stop(id)
		return
	if game.current_tick() >= walk[2]:
		_give_up(id)
		return
	if owner.in_reach(player, vehicle):
		_stop(id)
		if not owner.board(player, vehicle, walk[1]):
			_give_up(id)
		return
	var towards: Vector3 = vehicle.position()
	if _walker != null:
		_no_way = false
		towards = _walker.next(id, player.position, towards, 1.0 / float(game.tick_rate))
		if _no_way and player.position.distance_squared_to(vehicle.position()) > STRAIGHT * STRAIGHT:
			_give_up(id)
			return
	Input_.walk(commands, id, player.position, towards)


func _stop(id: int) -> void:
	_walking.erase(id)
	if _walker != null:
		_walker.forget(id)


func _give_up(id: int) -> void:
	_stop(id)
	_rest[id] = owner.game.current_tick() + roundi(REST_SECONDS * owner.game.tick_rate)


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
	if _crowd != null:
		var pair: Array = _crowd.on_foot(game.players(), owner.seated)
		_ids = pair[0]
		_feet = pair[1]
	else:
		_ids.clear()
		_feet.clear()
		for player in game.players():
			if player.is_alive() and not owner.seated.has(player.player_id):
				_ids.append(player.player_id)
				_feet.append(player.position)
	for i in int(_run_over.step(fast, _ids, _feet, delta)):
		var vehicle = owner.find(_run_over.hit_vehicles[i])
		var damage := GSDamage.make(String(vehicle.driver()).to_int(), _run_over.hit_ids[i], _run_over.hit_damage[i],
			game.combat.damage_type(FcContent.DAMAGE_WORLD))
		damage.weapon_id = vehicle.def.id
		damage.tick = game.current_tick()
		game.combat.apply_damage(damage)
