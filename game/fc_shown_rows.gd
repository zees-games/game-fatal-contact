extends RefCounted
## Where a rewound hitscan shot's shooter was shown every target, answered in gs-sim (under cvar sv_native_unlag,
## docs/native-server-tick.md): [code]GSSimUnlagShown[/code] does [code]unlag_rows[/code]'s walk and the net bridge's
## [code]shot_feet[/code] and [code]shot_crouch[/code] in one call, off the rewind history gs-sim already holds.

const FcNativePhases := preload("fc_native_phases.gd")

## What the walk replaces on the game, the bridge, a player's net and its position's declaration.
const GAME_HOOKS: PackedStringArray = ["unlag_position_at", "unlag_crouch_at", "unlag_position_between",
	"unlag_crouch_between", "ring_feet", "count_shot_rewind"]
const BRIDGE_HOOKS: PackedStringArray = ["shot_feet", "shot_crouch", "_shot_source", "_target_source", "_judged_ease",
	"_count_shot", "_position_wire"]
const NET_HOOKS: PackedStringArray = ["find_var"]
const VAR_HOOKS: PackedStringArray = ["wire_value", "_snap_vector3", "_snap_range", "_extent", "_position_bits"]

## Shots whose targets were stood here since start.
static var shots: int = 0

var _native: Object = null
var _missing := false
var _keys: Array[StringName] = []
## The game's and bridge's instance ids last asked about, and whether both are the stock ones.
var _asked_game: int = 0
var _asked_bridge: int = 0
var _stock := false
var _net_script: Script = null


## [code]unlag_rows[/code]'s rows for a shot of [param shooter] at [param view_tick], counted on [param game] as the script
## counts them; null when the script must stand the targets.
func rows(game: Object, ring: Object, shooter: int, view_tick: float) -> Variant:
	if _missing or ring == null or game.shot_debug:
		return null
	var feet: Callable = game.shot_feet_fn
	var bridge := feet.get_object()
	if bridge == null or not _is_stock(game, bridge, feet, game.shot_crouch_fn):
		return null
	var native := _ready_native()
	if native == null:
		return null
	var config: GSNetConfig = bridge.net.config if bridge.net != null else null
	var ahead := 0.0
	if config != null:
		ahead = config.max_extrapolation_sec * float(config.tick_rate)
		native.wire(config, config.world_extent, config.position_bits())
	native.limits(game.shot_bracket_max_span, game.shot_ease_max, ahead)
	var out: Variant = native.rows(ring, game._players, bridge._behaviours, game._died_tick, shooter, view_tick)
	if out == null:
		return null
	shots += 1
	var tallies: PackedInt64Array = native.tallies()
	var counts: Dictionary[StringName, int] = game.shot_rewind_counts
	for i in tallies.size():
		if tallies[i] > 0:
			counts[_keys[i]] = int(counts.get(_keys[i], 0)) + tallies[i]
	var last: int = native.last()
	if last >= 0:
		game._last_rewind_key = _keys[last]
	return out


func _ready_native() -> Object:
	if _native == null:
		if not GSSim.has(&"unlag_shown"):
			_missing = true
			FcNativePhases.warn_lacks("sv_native_unlag", "GSSimUnlagShown")
			return null
		_native = ClassDB.instantiate(&"GSSimUnlagShown")
		_native.setup(_is_plain, GSNetVar.Type.VECTOR3_POSITION)
		_keys.assign(_native.keys())
	return _native


## Whether the hooks are the stock bridge's own and no script changed what they, or the game's rewind, answer.
func _is_stock(game: Object, bridge: Object, feet: Callable, crouch: Callable) -> bool:
	if feet != Callable(bridge, &"shot_feet") or crouch != Callable(bridge, &"shot_crouch"):
		return false
	if game.get_instance_id() != _asked_game or bridge.get_instance_id() != _asked_bridge:
		_asked_game = game.get_instance_id()
		_asked_bridge = bridge.get_instance_id()
		# Loaded, not preloaded: both scripts reach this one.
		var base_bridge := _sibling("fc_net_bridge.gd")
		_stock = _extends(bridge.get_script(), base_bridge) \
				and not GSNativeHooks.overridden(bridge, base_bridge, BRIDGE_HOOKS, "shown rows") \
				and not GSNativeHooks.overridden(game, _sibling("fc_game.gd"), GAME_HOOKS, "shown rows")
	return _stock


## Whether [param net] and its position's declaration [param spec] (null: not sent) are the stock ones.
func _is_plain(net: Object, spec: Object) -> bool:
	if _net_script == null:
		_net_script = _sibling("fc_player_net.gd")
	return not GSNativeHooks.overridden(net, _net_script, NET_HOOKS, "shown rows") \
			and (spec == null or not GSNativeHooks.overridden(spec, GSNetVar, VAR_HOOKS, "shown rows"))


func _sibling(file: String) -> Script:
	return load((get_script() as Script).resource_path.get_base_dir().path_join(file))


static func _extends(script: Script, base: Script) -> bool:
	while script != null and script != base:
		script = script.get_base_script()
	return script != null
