extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")

## A map as wide as Source's whole extent gets a nav mesh, and a map change during its bake does not kill the host
## (Nightly fc-cold-host-crash-1). hill-classic is 624 m square: in one grid its spans overflowed Recast's 24-bit compact
## heightfield index, and the bake came back with 0 polygons or died with signal 11 in rcErodeWalkableArea on a worker,
## which showed as a crash a few seconds into a cold change. It now bakes in tiles (NAV_TILE_COLUMNS).
## The bake is waited out, then the map is reloaded and switched to harrington while hill-classic bakes.
##
## [codeblock]
## ./game.sh test headless_nav_big_map
## [/codeblock]
const BIG := &"hill-classic"
const OTHER := &"harrington"
const TICK_RATE := 64
const BOT := 1
## Seconds a bake gets to land (wall clock: headless frames are uncapped, so a frame budget ran out
## before the big bake did on a loaded box).
const WAIT_SEC := 300.0
## Frames the big map's bake runs before the switch away from it.
const MID_BAKE_FRAMES := 60
const CHECKS := 7
const SECTIONS := 1


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact nav big map")
	var game := FcGame.new()
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var big: FcMap = FcMap.by_id(BIG)
	var other: FcMap = FcMap.by_id(OTHER)
	_check(big != null and other != null and game.setup(big).ok, "the game sets up on %s" % BIG)
	if big == null or other == null:
		_report_sections(1, 0, SECTIONS, CHECKS)
		return
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	var _added := game.add_player(BOT, "Walker")
	game.start(0)
	game.tick({})
	await get_tree().process_frame

	var world := FcBots.world_for(game)
	world.join_edges = false
	var secs: float = await _landed(world)
	_check(secs >= 0.0, "the %s bake lands" % BIG, "%.1f s" % secs)
	var nav := world.nav_for_rides()
	var polys := nav.mesh.get_polygon_count() if nav != null and nav.mesh != null else 0
	_check(polys > 1000, "the %s mesh is one the bots route on" % BIG, "%d polygons in %d tiles" % [polys, nav.tiles_used if nav != null else 0])

	# The cold change's shape: the next map loads while the big map's bake is still running.
	_check(game.change_map(big).ok, "the game reloads %s" % BIG)
	await get_tree().process_frame
	world = FcBots.world_for(game)
	world.join_edges = false
	var _first := world.route(Vector3.ZERO, Vector3.ONE)
	for _f in MID_BAKE_FRAMES:
		await get_tree().process_frame
	_check(game.change_map(other).ok, "the game switches to %s while %s bakes" % [OTHER, BIG])
	await get_tree().process_frame
	world = FcBots.world_for(game)
	world.join_edges = false
	secs = await _landed(world)
	nav = world.nav_for_rides()
	polys = nav.mesh.get_polygon_count() if nav != null and nav.mesh != null else 0
	_check(secs >= 0.0, "the %s bake lands after the switch" % OTHER, "%.1f s" % secs)
	_check(polys > 1000, "the %s mesh is one the bots route on" % OTHER, "%d polygons" % polys)

	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	_report_sections(1, 1, SECTIONS, CHECKS)


## Asks [param world] for a route every frame until its map's bake has landed with a mesh; the seconds that took, or -1
## past [constant WAIT_SEC]. Only the bake: the ladder links joined after it are gs-bot's (Nightly gsbot-nav-settle-hang-1).
func _landed(world: FcBots.World) -> float:
	var started := Time.get_ticks_msec()
	var deadline := started + int(WAIT_SEC * 1000.0)
	while Time.get_ticks_msec() < deadline:
		# Asked as bots do: the ask is what starts the bake.
		var _asked := world.route_detail(Vector3.ZERO, Vector3.ONE)
		if _baked(world):
			return float(Time.get_ticks_msec() - started) / 1000.0
		await get_tree().process_frame
	return -1.0


func _baked(world: FcBots.World) -> bool:
	var nav := world.nav_for_rides()
	return nav != null and not nav.is_baking() and nav.mesh != null and nav.mesh.get_polygon_count() > 0
