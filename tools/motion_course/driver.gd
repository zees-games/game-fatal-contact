extends Node
## Tools only: drives a server's bots along the motion course (course.gd) instead of letting FcBots think.
##
## [codeblock]
## var driver := Driver.install(module.bridge, game)   # bots stand on their spots from now on
## driver.start()                                      # course tick 0 is DEFAULT_LEAD seconds later
## [/codeblock]
##
## Bot i (order of [method FcNetBridge.bot_ids]) stands at its segment spot + step * i. Add the bots before [method start] and
## set the bot quota's mode to "fixed", or the quota removes them.

## Course ticks before a segment that its bots are put on the spot.
const SETTLE_TICKS := 30
const Course := preload("course.gd")
const FcContent := preload("../../game/fc_content.gd")
const FcPlayer := preload("../../game/fc_player.gd")
const FcPlayerNet := preload("../../game/fc_player_net.gd")

## Seconds between [method start] and course tick 0: past spawn protection (3 s), with room for the first teleport to settle.
const DEFAULT_LEAD := 5.0
const HIT_DAMAGE := 20.0
const KILL_DAMAGE := 1000.0

const _MOVE_BUTTONS: Dictionary = {
	"jump": GSFpsCommand.BUTTON_JUMP, "crouch": GSFpsCommand.BUTTON_CROUCH,
	"sprint": GSFpsCommand.BUTTON_SPRINT, "walk": GSFpsCommand.BUTTON_WALK,
}
## "melee" is the quick melee (the pack's bash, on BUTTON_ALT). A weapon without one (the knife) ignores it: its attack is "fire".
const _FIRE_BUTTONS: Dictionary = {
	"fire": GSWeaponCommand.BUTTON_ATTACK, "reload": GSWeaponCommand.BUTTON_RELOAD,
	"aim": GSWeaponCommand.BUTTON_USER_0, "melee": GSWeaponCommand.BUTTON_ALT,
}

## A bot was hit or killed by the course ([param event] &"hit" or &"die").
signal event_fired(bot: int, event: StringName, course_tick: int)

## What a bot holds where the course names no weapon; &"" keeps whatever it spawned with.
var weapon: StringName = &""
## `func(bot: int, course_tick: int) -> Dictionary` in [method Course.command]'s shape; weapons.gd's goes here.
var source: Callable = Course.command
## The segments run, [method Course.segments]'s shape.
var plan: Array = []

var _bridge: Object = null
var _game: Object = null
var _start := -1
var _lead := -1.0
var _tick := 0
var _done_tick := -1
## Bot index -> start of the segment it was last placed for.
var _placed: Dictionary = {}


## The driver, added under [param bridge] (the server's FcNetBridge); [param game] is its FcGame.
static func install(bridge: Node, game: Object) -> Node:
	var driver: Node = load("res://tools/motion_course/driver.gd").new()
	driver.name = "MotionDriver"
	driver.set("_bridge", bridge)
	driver.set("_game", game)
	bridge.add_child(driver)
	bridge.set("bots_scripted", true)
	bridge.connect(&"bots_due", Callable(driver, &"_drive"))
	return driver


func _ready() -> void:
	weapon = FcContent.Roles.resolve(&"primary")
	if plan.is_empty():
		plan = Course.segments()


## Course tick 0 comes [param lead] seconds after the next server tick.
func start(lead: float = DEFAULT_LEAD) -> void:
	_lead = lead
	_start = -1
	_done_tick = -1
	_placed.clear()


## Negative until the course starts.
func course_tick() -> int:
	if _start < 0:
		return -1
	return floori(float(_tick - _start) * Course.TICK_RATE / float(_game.get("tick_rate")))


## The segment being run, &"" before the start, in a gap and after the end.
func segment() -> StringName:
	var at := course_tick()
	var s := _segment_at(at)
	return s.name if not s.is_empty() and at >= int(s.start) else &""


func finished() -> bool:
	return _start >= 0 and _segment_at(course_tick()).is_empty()


func _segment_at(at: int) -> Dictionary:
	for s: Dictionary in plan:
		if at < int(s.start) + int(s.ticks):
			return s
	return {}


func _drive(tick: int) -> void:
	_tick = tick
	if _start < 0 and _lead >= 0.0:
		_start = tick + roundi(_lead * float(_game.get("tick_rate")))
	var now := course_tick()
	var segment_now := _segment_at(maxi(now, 0))
	var ids: Array[int] = _bridge.call(&"bot_ids")
	var nets: Dictionary = _bridge.get("_behaviours")
	for i in ids.size():
		var net: FcPlayerNet = nets.get(ids[i])
		if net == null or net.player == null:
			continue
		if not segment_now.is_empty():
			_place(i, net.player, segment_now, now)
		_command(i, net, segment_now, now)
	# Course ticks a slow server skips still deliver their events.
	if _start >= 0 and now > _done_tick:
		for at in range(maxi(_done_tick + 1, 0), now + 1):
			_events(ids, nets, at)
		_done_tick = now


## Once per segment, late in the gap before it: back to the spot, holding the weapon. Not earlier, because the match may
## still respawn everybody in the first ticks after it starts, which would undo the teleport.
func _place(i: int, player: FcPlayer, s: Dictionary, now: int) -> void:
	if now >= int(s.start) or now < int(s.start) - SETTLE_TICKS or int(_placed.get(i, -1)) == int(s.start) or not player.health.alive:
		return
	_placed[i] = int(s.start)
	var spot: Dictionary = Course.SPOTS[s.spot]
	player.controller.teleport(spot.at + spot.step * i, rad_to_deg(float(spot.yaw)), 0.0)
	var slot := _slot_of(player, weapon)
	if slot > 0:
		player.arsenal.equip(slot)


## The slot [param id] is in, given to the player first if it is not carried; 0 for none.
func _slot_of(player: FcPlayer, id: StringName) -> int:
	if id == &"" or player.arsenal == null:
		return 0
	var def := player.arsenal.catalogue.get_def(id)
	if def == null:
		return 0
	var held: GSWeaponSlot = player.arsenal.slot_at(def.slot)
	if held == null or held.id() != id:
		var given := player.arsenal.give(id)
		if not given.ok:
			push_warning("motion driver: %s" % given.error)
			return 0
	return def.slot


func _command(i: int, net: FcPlayerNet, s: Dictionary, now: int) -> void:
	var move := GSFpsCommand.new()
	var fire := GSWeaponCommand.new()
	if not s.is_empty():
		var spot: Dictionary = Course.SPOTS[s.spot]
		var cmd: Dictionary = source.call(i, now) if _start >= 0 and now >= int(s.start) else {}
		move.yaw = rad_to_deg(float(spot.yaw) + float(cmd.get("yaw", 0.0)))
		move.pitch = rad_to_deg(float(cmd.get("pitch", 0.0)))
		move.move = cmd.get("move", Vector2.ZERO)
		for action: String in cmd.get("actions", PackedStringArray()):
			move.buttons |= int(_MOVE_BUTTONS.get(action, 0))
			fire.buttons |= int(_FIRE_BUTTONS.get(action, 0))
		var wanted: StringName = cmd.get("weapon", &"")
		if wanted != &"":
			fire.slot = _slot_of(net.player, wanted)
	fire.yaw = move.yaw
	fire.pitch = move.pitch
	net.last_move = move
	net.last_fire = fire
	net.last_view_lag = -1.0
	net.last_view_back = -1
	net.last_view_tick = -1
	net.last_view_base = -1


func _events(ids: Array[int], nets: Dictionary, at: int) -> void:
	var s := _segment_at(at)
	if s.is_empty() or at < int(s.start):
		return
	for i in ids.size():
		var cmd: Dictionary = source.call(i, at)
		var event: StringName = cmd.get("event", &"")
		var net: FcPlayerNet = nets.get(ids[i])
		if event == &"" or net == null or net.player == null or not net.player.health.alive:
			continue
		var attacker := ids[(i + 1) % ids.size()] if ids.size() > 1 else 0
		var combat: Object = _game.get("combat")
		var damage := GSDamage.make(attacker, ids[i], HIT_DAMAGE if event == &"hit" else KILL_DAMAGE,
				combat.call(&"damage_type", FcContent.DAMAGE_BULLET))
		damage.tick = _tick
		combat.call(&"apply_damage", damage)
		event_fired.emit(i, event, at)
