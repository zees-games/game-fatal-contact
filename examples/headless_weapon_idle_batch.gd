extends GSGameCheckSuite

const FcBots := preload("../game/fc_bots.gd")
const FcGame := preload("../game/fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcRosterGuns := preload("../game/fc_roster_guns.gd")
const NativeLaneSwitch := preload("native_lane_switch.gd")

## The one native call a flush makes for idle and cooling guns (GSSimRigIdle) plays the same match as every rig ticking itself.
## The passes that end a gun's whole turn before that call are off for these, and one more match with them on (the default)
## must be the same and end its guns in gs-sim. Needs the library.

const TICK_RATE := 33
const BOTS := 16
const SECONDS := 15.0

const SECTIONS := 1
const CHECKS := 5


## Stands in front of the native step: counts what it ended, or declines every rig when [member inner] is null.
class Counted extends RefCounted:
	var inner: RefCounted
	var ended := 0


	func run(rigs: Array, commands: Array, ticks: PackedInt64Array, cooling: PackedByteArray, rows: PackedFloat64Array, stride: int,
			gate: bool) -> Array:
		if inner == null:
			var none: Array = []
			none.resize(rigs.size())
			return none
		var out: Array = inner.call(&"run", rigs, commands, ticks, cooling, rows, stride, gate)
		ended += out.size() - out.count(null)
		return out


var _entered := 0
var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: the idle weapon batch plays the same match")
	FcBots.tiers.above = -1
	_entered += 1
	_check(GSSim.has(&"rig_idle"), "gs-sim has the rig_idle module")
	var passes := NativeLaneSwitch.new()
	passes.off()
	var off := await _play(false)
	var again := await _play(false)
	var on := await _play(true)
	passes.restore()
	var ended0 := FcRosterGuns.ended
	var shipped := await _play(true)
	var ended := FcRosterGuns.ended - ended0
	_check(off[0].size() > 10 and off[0] == again[0], "the match is deterministic (%d digests, %d kills)" % [off[0].size(), off[1]])
	_check(on[0] == off[0], "the native step plays the match the rigs play one by one (%d kills)" % on[1])
	_check(on[2] > 100 and off[2] == 0, "the weapons really ran through it (%d weapon ticks)" % on[2])
	_check(shipped[0] == off[0] and ended > 0, "as shipped, with every pass on, it is the same match and gs-sim ended the guns (%d)" % ended)
	_completed += 1
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


## One match: [digests, kills, weapon ticks the native step ended]. [param native] false: every rig ticks itself.
func _play(native: bool) -> Array:
	var game := FcGame.new()
	game.name = "Arena_%d" % int(native)
	game.tick_rate = TICK_RATE
	game.score_limit = 100000
	game.time_limit_sec = 0.0
	game.headless = true
	game.is_authority = true
	game.register_service = false
	var counted := Counted.new()
	counted.inner = game._idle_batch if native else null
	game._idle_batch = counted
	add_child(game)
	var _setup := game.setup(FcMap.dm_box())
	game.match_node.rules.warmup_sec = 0.0
	game.match_node.rules.countdown_sec = 0.0
	game.match_node.rules.respawn_delay_sec = 1.0
	var kills := [0]
	game.player_killed.connect(func(_entry: GSKillFeed.Entry) -> void: kills[0] += 1)
	var players: Array = []
	var minds: Array = []
	for i in BOTS:
		var made := game.add_player(100 + i, "Bot%d" % i)
		if made.ok:
			players.append(made.value)
			var mind := FcBots.Mind.new()
			mind.seed = 100 + i
			minds.append(mind)
	game.start(0)
	game.tick({})
	await get_tree().process_frame
	var digests := PackedStringArray()
	var window := PackedStringArray()
	for tick_index in int(SECONDS * TICK_RATE):
		var tick := game.current_tick()
		var commands := {}
		for i in players.size():
			var pair: Array = FcBots.think(game, players[i], minds[i], tick, float(TICK_RATE))
			var move: GSFpsCommand = pair[0]
			var fire: GSWeaponCommand = pair[1]
			commands[players[i].player_id] = pair
			window.append("%d:%.4f,%.4f,%d,%d" % [i, move.yaw, move.pitch, move.buttons, fire.buttons])
			var state: GSFpsState = players[i].controller.state if players[i].controller != null else null
			if state != null:
				window.append("%.4f,%.4f,%.4f" % [state.position.x, state.position.y, state.position.z])
			if players[i].health != null:
				window.append("%.3f" % players[i].health.health)
		game.tick(commands)
		if tick_index % 10 == 9:
			digests.append(" ".join(window).md5_text())
			window.clear()
		# One physics step every 8 ticks, never "a frame" (headless_botthreads says why).
		if tick_index % 8 == 0:
			await get_tree().physics_frame
	remove_child(game)
	game.queue_free()
	await get_tree().process_frame
	return [digests, kills[0], counted.ended]

