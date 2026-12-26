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
