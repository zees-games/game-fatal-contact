extends RefCounted
## The roster's weapon turns in gs-sim's GSSimWorld (`sv_rust_tick`): who is seated, and the rules they share. gs-sim's
## `fc_tick/gun_turn.rs` runs the turns every tick on the members below and asks here only when one of them changed. A player it cannot seat, a weapon with its
## own script and a tick the roster changed on keep the script turn, each reason logged once.

const FcPlayerBody := preload("fc_player_sim.gd")
const FcRosterGuns := preload("fc_roster_guns.gd")
const FcRustShots := preload("fc_rust_shots.gd")
const FcRustWalls := preload("fc_rust_walls.gd")
const FcSideLoops := preload("fc_side_loops.gd")
const FcWeaponRoles := preload("fc_weapon_roles.gd")
## By path: a gs-weapon below [constant GUNS_LEVEL] has no such script, and this file must still parse.
const GUNS_SCRIPT := "res://addons/gs_weapon/runtime/gs_weapon_native_world.gd"
const GUNS_LEVEL := 92
const WORLD_API := 8
const CHANNEL := &"rust_tick"
const FIRED := 44
## The strike's numbers as GSSimWorld takes them: the arc (AwWeaponBash.ARC_DEGREES, halved there), rays, recoil.
const BASH_SHAPE: PackedFloat64Array = [22.0, 3.0, 0.8, 0.0]

static var _side_bits: Object = ClassDB.instantiate(&"GSSimFcSideBits")

## This tick's weapon turns may be left for gs-sim to take after the loop.
var turns_on := false
## The batched loop runs this tick, so they are.
var armed := false
## Native turns taken since the start, for a harness.
var turns := 0
## The shots these turns fire, and their damage.
var shots := FcRustShots.new()
## What the turns leave to be posted by the game, in turn order.
var post_ids := PackedInt64Array()
var post_moves: Array[GSFpsCommand] = []
var post_outcomes: Array[GSWeaponOutcome] = []

var _world: Object = null
var _guns: RefCounted = null
## The [code]GSSimFcGunTurns[/code] with the loops around the turns.
var _turned: Object = null
## The arsenals [member _guns] seated by player id, its own dictionary.
var _seated: Dictionary = {}  # perf-lint: allow untyped_array the exporter's own dictionary
var _state: Object = null
var _rate := 0
var _ads: AwAdsRules = null
var _ads_revision := -1
var _broken := ""
var _waited := 0
var _said: Dictionary = {}
var _told_sprint := false
## Who is seated, and the arsenal each player was last tried with (seated or refused).
var _players: Dictionary[int, FcPlayerBody] = {}
var _tried: Dictionary[int, GSWeaponArsenal] = {}
## This tick's orders, in the order the loop reached the players.
var _ordered: Array[FcPlayerBody] = []
var _moves: Array[GSFpsCommand] = []
## The whole roster as the world is bound to it.
var _bound := PackedInt64Array()
## The [code]GSSimFcGunOrders[/code] the loop orders this tick's turns from; taken after the loop.
var orders: Object = null
## Ids whose turn the script takes this tick; the native outcomes and their fired rows.
var _by_script: Dictionary[int, bool] = {}
var _outcomes: Dictionary[int, GSWeaponOutcome] = {}
var _at: Dictionary[int, int] = {}
var _numbers: Dictionary[StringName, int] = {}
var _bash_row := PackedFloat64Array()
## settle slack, blocks fire, follows the barrel: one set for the roster, the first ordered player's.
var _rules := Vector3(-1.0, 0.0, 0.0)
var _rules_owed := true
## The strike's damage type as the exporter numbers it; -1 until gs-sim asked for it.
var _strike := -1
var _roster := FcRosterGuns.new()
var _walls := FcRustWalls.new()


func _init() -> void:
	_turned = FcSideLoops.make_native(&"GSSimFcGunTurns", &"finish")
	if _turned == null:
		_broken = "gs-sim has no GSSimFcGunTurns"
	orders = FcSideLoops.make_native(&"GSSimFcGunOrders", &"order")
	if orders == null:
		_broken = "gs-sim has no GSSimFcGunOrders"


## False once gs-sim or gs-weapon turned out too old for the weapon turns.
func can_run() -> bool:
	return _broken.is_empty()


## The script takes this seated player's turn: the lane's copy of its rig is out of date.
# hot-script: only for the wearer of a parachute
func script_turn(id: int) -> void:
	if _players.has(id):
		_guns.call(&"lane_stale", id)  # perf-lint: allow dynamic_call the exporter is loaded by path; only for a parachute


## Hands every seated player back to the script, with the rig state its next script turn starts from.
func stand_down(_tick: int) -> void:
	_forget_orders()
	_state = null
	_tried.clear()
	_roster.clear()
	if _players.is_empty():
		return
	for id: int in _players:
		var p := _players[id]
		if not is_instance_valid(p):
			continue
		p.rust_turn = false
		if p.weapons != null and p.arsenal != null:
			p.weapons._previous_command = p._command.duplicate_command()
			p.weapons._charge_started = p.arsenal._charge_started
			p.weapons._trigger_down = p._command.is_pressed(GSWeaponCommand.BUTTON_ATTACK)
	_players.clear()
	_guns.call(&"clear")  # perf-lint: allow dynamic_call the exporter is loaded by path; only when the roster changed


func _forget_orders() -> void:
	if orders != null:
		orders.clear()
	_ordered.clear()
	_moves.clear()


func _open(world: Object) -> bool:
	if ClassDB.class_get_integer_constant(&"GSSimWorld", &"API") < WORLD_API:
		_broken = "GSSimWorld's API is below %d" % WORLD_API
	elif GSAddonApi.build_level("gs_weapon") < GUNS_LEVEL or not ResourceLoader.exists(GUNS_SCRIPT):
		_broken = "gs-weapon's API is below %d" % GUNS_LEVEL
	else:
		_world = world
		_new_guns()
	if _broken.is_empty():
		_walls.open(_world)
		_world.call(&"set_wall_barrel", _wall)  # perf-lint: allow dynamic_call once a match; gs-sim is reached by name
		GSLog.info(CHANNEL, "sv_rust_tick: weapon turns run in GSSimWorld")
		shots.open(_world)
		shots.bind(_guns)
		return true
	GSLog.info(CHANNEL, "sv_rust_tick: weapon turns stay in script: %s" % _broken)
	return false


## A fresh exporter: definitions go over again.
func _new_guns() -> void:
	_guns = (load(GUNS_SCRIPT) as GDScript).new()
	_seated = _guns.get(&"_arsenals")
	if not _guns.call(&"open", _world):  # perf-lint: allow dynamic_call the exporter is loaded by path; once a match
		_broken = "the gs-weapon exporter refused this gs-sim"
	_guns.set(&"rig_out", _rig_out)
	_guns.set(&"rig_in", Callable(_turned, &"rig_in").bind(_players))
	var defs: RefCounted = _guns.get(&"defs")  # perf-lint: allow dynamic_call as above
	defs.set(&"extend", _extend)
	_bash_row.clear()
	_rules_owed = true
	_strike = -1


func _bind(state: Object) -> bool:
	_new_guns()
	if not _broken.is_empty():
		return false
	if not _world.call(&"bind_players", state):  # perf-lint: allow dynamic_call when the roster changed; gs-sim is reached by name
		_say_once("GSSimWorld refused the player state: weapon turns stay in script")
		return false
	_state = state
	_ads = null
	shots.bind(_guns)
	return true


func _seat(id: int, p: FcPlayerBody) -> void:
	var rig := p.weapons
	if rig == null or not p.arsenal._ready_for_use:
		return
	_tried[id] = p.arsenal
	if _players.has(id):
		_players.erase(id)
		_guns.call(&"unseat", id)  # perf-lint: allow dynamic_call when a player got another arsenal
	if not p.rust_lamp:
		return
	if rig.role != AwWeaponRig.Role.SERVER:
		_say_once("a player with a view (a listen host) keeps the script weapon turn")
		return
	if rig._bash == null or not rig.allow_bash:
		_say_once("a rig without a bash keeps the script weapon turn")
		return
	if _players.is_empty():
		_ads = p.ads_rules
		_rate = p._tick_rate
	elif p.ads_rules != _ads or p._tick_rate != _rate:
		_say_once("a player with its own sights rules keeps the script weapon turn")
		return
	_players[id] = p
	if not _guns.call(&"seat", id, p.arsenal):  # perf-lint: allow dynamic_call when a player got another arsenal
		_players.erase(id)


func say_waiting() -> void:
	_say_once("weapon turns stay in script while the batched native tick does not run or hold every player (FcNativeTick off, or an old gs-sim)")


func say_sprint() -> void:
	_told_sprint = true
	_say_once("players with other sprint rules than the first keep the script weapon turn")


func rules_refused() -> void:
	_broken = "GSSimWorld refused the turn rules"
	GSLog.warn(CHANNEL, "sv_rust_tick: weapon turns go back to script: %s" % _broken)


func _turn_rules(strike: int) -> Dictionary:
	var out := {"settle_slack": int(_rules.x), "sprint_blocks_aim": false, "sprint_blocks_fire": _rules.y != 0.0,  # perf-lint: allow alloc when a rule changed
		"sprint_shot_follows_barrel": _rules.z != 0.0}
	if not _bash_row.is_empty():
		out["bash"] = PackedFloat64Array([_bash_row[0], _bash_row[1], _bash_row[2], strike,  # perf-lint: allow alloc when a rule changed
			BASH_SHAPE[0], BASH_SHAPE[1], BASH_SHAPE[2], BASH_SHAPE[3]])
	return out


## The rig's own clocks, columns 14 to 22 of a GSSimWorld clock row, before the arsenal goes over.
func _rig_out(id: int, clocks: PackedFloat64Array) -> PackedFloat64Array:
	var p := _players[id]
	var defs: RefCounted = _guns.get(&"defs")  # perf-lint: allow dynamic_call loaded by path; only when a script wrote to an arsenal
	_walls.send(id, p.weapons, p.arsenal, defs.get(&"index_by_def"))  # perf-lint: allow dynamic_call as above
	return orders.rig_out(id, clocks, _players)


## fc-weapons' part of a definition row: the sights, the barrel in a sprint and at a wall, the strike.
func _extend(def: GSWeaponDef, row: Dictionary) -> void:
	if not _numbers.has(def.id):
		_numbers[def.id] = _numbers.size() + 1
	row["id"] = _numbers[def.id]
	var art: AwWeaponVisual = AwWeaponArtTable.table().get(def.id, null)
	if _ads != null and def.tuning is GSWeaponBallistics:
		_ads.set_def_row(def.id, def.params.get("ads"))
		if _ads.enabled_for(def.id) and (art == null or art.aim_enabled):
			row["ads"] = PackedFloat64Array([_ads.aim_time_for(def.id, art.aim_time if art != null else 0.16),
				_ads.move_speed_for(def.id), _ads.spread_for(def.id), _ads.recoil_for(def.id),
				_ads.quickscope_fire_min_for(def.id), float(art != null and art.aim_scoped)])
	if art != null:
		var rot: Vector3 = art.sprint_rotation if art.sprint_rotation.is_finite() else AwWeaponArtTable.sprint_view(art.pose)[1]
		row["sprint_barrel"] = Basis.from_euler(Vector3(deg_to_rad(rot.x), deg_to_rad(rot.y), deg_to_rad(rot.z))) * Vector3.FORWARD
		row["wall_barrel"] = _ads != null and _ads.wall_shot_for(def.id)
		var wall := _walls.row(_ads, def.id) if row["wall_barrel"] else PackedFloat64Array()
		if not wall.is_empty():
			row["wall_row"] = wall
	if not AwWeaponBash.can_bash(def):
		return
	var bash := PackedFloat64Array([def.param_float(&"bash_damage", 40.0), def.param_float(&"bash_reach", 1.9),
		maxi(1, def.param_int(&"bash_cooldown_ticks", 51))])
	if _bash_row.is_empty():
		_bash_row = bash
		_rules_owed = true
	row["can_bash"] = bash == _bash_row
	if bash != _bash_row:
		_say_once("%s cannot bash natively: GSSimWorld takes one strike for every weapon" % def.id)


## Where the hands turn a barrel at a wall, in the view's space; zero for no wall in front. Asked inside the turns.
func _wall(id: int, weapon: int, origin: Vector3, direction: Vector3, speed: float, sights: float, strafe: float) -> Vector3:
	var p: FcPlayerBody = _players.get(id)
	if p == null:
		return Vector3.ZERO
	var defs: RefCounted = _guns.get(&"defs")  # perf-lint: allow dynamic_call loaded by path; only for a weapon that follows a wall
	var def: GSWeaponDef = (defs.get(&"defs") as Array)[weapon]  # perf-lint: allow dynamic_call as above
	var art: AwWeaponVisual = AwWeaponArtTable.table().get(def.id, null)
	if art == null:
		return Vector3.ZERO
	var turn := p.weapons.wall_barrel(origin, direction, art, speed, sights, strafe)
	return Vector3.ZERO if turn == Basis.IDENTITY else turn * Vector3.FORWARD


# native-twin: GSSimFcSideBits.say_once
func _say_once(what: String) -> void:
	if _side_bits.say_once(_said, what):
		GSLog.info(CHANNEL, "sv_rust_tick: %s" % what)
