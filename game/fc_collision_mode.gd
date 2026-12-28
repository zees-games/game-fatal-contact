extends RefCounted

## `mp_playercollision`: who stops at whom, as one choice over gs-team's `mp_teamblock` and `mp_enemyblock`.
## Those two stay what clients follow; setting either one moves this cvar with it.

const CVAR := "mp_playercollision"
## Value to `[team mates block, enemies block]`.
const MODES: Dictionary[String, Array] = {
	"none": [false, false], "enemy": [false, true], "team": [true, false], "all": [true, true],
}

var _rules: Object = null
var _cvar: GSConVar = null
## Both cvars are set one after the other: the half-way pair is not a mode to report.
var _setting := false


## The mode [param rules] stand in.
static func mode_of(rules: Object) -> String:
	var config: Object = rules.get(&"config")
	var held := [bool(config.get(&"team_block")), bool(config.get(&"enemy_block"))]
	for mode: String in MODES:
		if MODES[mode] == held:
			return mode
	return "enemy"


## Solo, with no console: puts [param mode] straight on [param rules]; false for a mode nobody knows.
static func set_on(rules: Object, mode: String) -> bool:
	if not MODES.has(mode):
		return false
	var pair: Array = MODES[mode]
	rules.call(&"set_cvar", "mp_teamblock", "1" if pair[0] else "0")
	rules.call(&"set_cvar", "mp_enemyblock", "1" if pair[1] else "0")
	return true


## Server: [param game]'s block rules (the same a client builds), their cvars and chat commands on [param host], and this
## cvar over them; the value is the new instance. Without them a server stops everybody while a client predicts walking
## through a team mate.
static func serve(game: Object, add_cvar: Callable, console: Object, host: Object) -> GSResult:
	# A module reload took the cvars with it, and bound rules cannot be bound twice: they are built again, keeping
	# what was chosen at the console and by the players.
	var lost: Object = null
	if game.get(&"noblock") == null or (game.get(&"noblock_bound") and console.call(&"find_cvar", "mp_teamblock") == null):
		lost = game.get(&"block_rules") if game.get(&"noblock_bound") else null
		var made: GSResult = game.call(&"make_noblock")
		if not made.ok:
			return made
	var blocking: GSGameNoblock = game.get(&"noblock")
	if lost != null:
		var held: Object = blocking.rules.get(&"config")
		for field: String in GSGameNoblock.CVAR_FIELDS:
			held.set(field, (lost.get(&"config") as Object).get(field))
	if not game.get(&"noblock_bound"):
		var bound := blocking.bind(add_cvar, host)
		if not bound.ok:
			return bound.wrap("noblock")
		game.set(&"noblock_bound", true)
	if lost != null:
		var state: GSConVar = console.call(&"find_cvar", "mp_blockstate")
		if state != null:
			state.force_set(String(lost.call(&"state_string")))
	var mode := new()
	if not mode.bind(add_cvar, console, blocking.rules):
		return GSResult.fail(GSError.CODE_STATE, "cvar %s was not added" % CVAR)
	return GSResult.success(mode)


## Server: adds the cvar over [param rules], already bound to their own cvars on [param console].
## Its default is what the config files made of them.
func bind(add_cvar: Callable, console: Object, rules: Object) -> bool:
	_rules = rules
	_cvar = add_cvar.call(CVAR, mode_of(rules), "Player collision: none, enemy (team mates pass through), team or all",
		GSConVar.FLAG_NOTIFY) as GSConVar
	if _cvar == null:
		return false
	_cvar.validator = _check
	_cvar.changed.connect(_on_changed.bind(console))
	rules.connect(&"changed", _follow_rules)
	return true


func _check(value: String) -> GSResult:
	if MODES.has(value):
		return GSResult.success(value)
	return GSResult.fail(GSError.CODE_INVALID, "%s is none, enemy, team or all." % CVAR)


func _on_changed(_old: String, value: String, console: Object) -> void:
	if _setting:
		return
	if not MODES.has(value):
		_follow_rules()
		return
	_setting = true
	var pair: Array = MODES[value]
	var names: PackedStringArray = ["mp_teamblock", "mp_enemyblock"]
	for i in names.size():
		var cv: GSConVar = console.call(&"find_cvar", names[i])
		if cv != null:
			cv.force_set("1" if pair[i] else "0")
	_setting = false


func _follow_rules() -> void:
	if _setting or _cvar == null:
		return
	_setting = true
	_cvar.force_set(mode_of(_rules))
	_setting = false
