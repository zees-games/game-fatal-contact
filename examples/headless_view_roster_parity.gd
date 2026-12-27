extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcNetBridge := preload("../game/fc_net_bridge.gd")
const FcNetCommand := preload("../game/fc_net_command.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerNet := preload("../game/fc_player_net.gd")
const FcShotTargets := preload("../game/fc_shot_targets.gd")

## The targets a firing command names are the same from gs-sim's kept roster as from a list
## of the living this suite gathers per shot, through deaths, respawns, a leave, a join and a predicted player. Fails when gs-net or gs-sim
## cannot take the roster.

const TICK_RATE := 66
const PLAYERS := 12
const TICKS := 300

const SECTIONS := 1
const CHECKS := 7

var _entered := 0
var _completed := 0


## What the interpolator draws into.
class Feet extends GSNetBehaviour:
	var net_position := Vector3.ZERO


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	Engine.physics_ticks_per_second = TICK_RATE
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the view target roster, gs-sim against the script")
	await _roster_section()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _roster_section() -> void:
	_entered += 1
	_check(ClassDB.class_exists(FcShotTargets.ROSTER_CLASS), "the library has GSSimViewRoster")
	var game := FcGame.new()
	game.name = "Arena_roster"
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	var net := GSNetManager.new()
	var config := GSNetConfig.new()
	config.tick_rate = TICK_RATE
	config.sim_interp = true
	config.lean_interp = true
	net.interpolator = GSNetInterpolator.new(config)
	net.registry = GSNetRegistry.new(false, 2)
	_check(net.interpolator.keeps_draws() and net.interpolator.has_method(&"view_roster_targets"),
		"the interpolator keeps its draws and takes a roster")

	var identities: Array[GSNetIdentity] = []
	var behaviours: Dictionary = {}
	_fill(game, identities, behaviours)
	game.start(0)
	game.tick({})
	await get_tree().physics_frame

	var kept := FcShotTargets.new()
	var seen := _run_ticks(game, net, identities, behaviours, kept)
	var diverged: int = seen["diverged"]
	var named: int = seen["named"]
	var deaths: int = seen["deaths"]
	var gone: FcPlayerNet = seen["gone"]
	_check(kept._registry == net.registry and not kept._stale,
		"the roster is filed and current")
	_check(net.interpolator.view_roster_targets(kept._roster, &"net_position", Vector3.ZERO, Vector3.FORWARD,
		PackedFloat64Array([500, -2.0, 497.6, 500, 0, -1, -1, FcNetBridge.SHOT_BRACKET_SLACK, 6.0, FcNetCommand.EASE_PER_M])) is Array,
		"the roster call answers")
	_check(named > TICKS, "targets were named (%d)" % named)
	_check(deaths > 6 and gone != null, "players died, came back, left and joined")
	_check(diverged < 0, "every shot's targets are the gathered list's", "first differing tick %d" % diverged)
	for id: int in behaviours:
		var other: FcPlayerNet = behaviours[id]
		other.free()
	for identity in identities:
		for b: GSNetBehaviour in identity.behaviours:
			b.free()
		identity.free()
	net.free()
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	_completed += 1


## One networked copy per player, the first of them predicted.
func _fill(game: FcGame, identities: Array[GSNetIdentity], behaviours: Dictionary) -> void:
	for i in PLAYERS:
		var made := game.add_player(100 + i, "P%d" % i)
		var identity := GSNetIdentity.new()
		identity.net_id = 10 + i
		identity.predicted = i == 0
		var feet := Feet.new()
		identity.behaviours.append(feet)
		identities.append(identity)
		var other := FcPlayerNet.new()
		other.identity = identity
		other.player = made.value
		behaviours[100 + i] = other


## The roster and a gathered list asked the same shot every tick; what was named, who died and where they first differed.
func _run_ticks(game: FcGame, net: GSNetManager, identities: Array[GSNetIdentity], behaviours: Dictionary,
		kept: FcShotTargets) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = 8181
	var diverged := -1
	var named := 0
	var deaths := 0
	var gone: FcPlayerNet = null
	for t in TICKS:
		var tick := 100 + t
		for id: int in behaviours:
			var other: FcPlayerNet = behaviours[id]
			var at := Vector3(sin(t * 0.03 + id) * 9.0, 0.0, -6.0 - fmod(id * 1.7 + t * 0.02, 8.0))
			other.player.global_position = at
			other.net_position = at + Vector3(rng.randf_range(-0.3, 0.3), 0.0, 0.0)
			net.interpolator.push(other.identity.net_id, tick, {&"net_position": other.net_position})
		net.interpolator.apply_frame(identities, float(tick))
		if t % 23 == 11:
			var health: GSHealth = (behaviours[100 + rng.randi_range(1, 7)] as FcPlayerNet).player.health
			health.alive = not health.alive
			deaths += 1
		if t == 90:
			gone = behaviours[108]
			var _e := behaviours.erase(108)
			net.registry.unregistered.emit(gone.identity.net_id, gone.identity)
		if t == 180:
			behaviours[108] = gone
			net.registry.registered.emit(gone.identity)
		var aim := Vector3(sin(t * 0.11) * 0.5, -0.05, -1.0).normalized()
		var room := Vector2(tick - 4, tick - 2) if t % 3 == 0 else Vector2(-1, -1)
		var shot := PackedFloat64Array([tick, cos(deg_to_rad(40.0)) if t % 7 != 0 else -2.0, tick - 2.4, tick, t % 2, room.x, room.y,
			FcNetBridge.SHOT_BRACKET_SLACK, 6.0, FcNetCommand.EASE_PER_M])
		var eye := Vector3(0.0, 1.6, 0.0)
		var a: Variant = _listed(net.interpolator, behaviours, eye, aim, shot)
		var b: Variant = kept.ask(net, behaviours, eye, aim, shot)
		if a is Array:
			named += (a as Array).size()
		if diverged < 0 and var_to_str(a) != var_to_str(b):
			diverged = t
	return {"diverged": diverged, "named": named, "deaths": deaths, "gone": gone}


## The same shot over the living remote players listed one by one.
func _listed(interpolator: GSNetInterpolator, behaviours: Dictionary, eye: Vector3, aim: Vector3, shot: PackedFloat64Array) -> Variant:
	var ids := PackedInt64Array()
	var bodies := PackedVector3Array()
	var feet := PackedVector3Array()
	for id: int in behaviours:
		var other: FcPlayerNet = behaviours[id]
		if other.identity.predicted or not other.player.is_alive():
			continue
		var _a := ids.append(other.identity.net_id)
		_a = bodies.append(other.player.global_position)
		_a = feet.append(other.net_position)
	return interpolator.view_targets(ids, bodies, feet, &"net_position", eye, aim, shot)
