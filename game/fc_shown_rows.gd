extends RefCounted
## Makes gs-sim's rewind of a shot ([code]GSSimFcRewind[/code], docs/native-server-tick.md) and answers what it asks: whether
## a script changed one of the hooks it stands the targets by. One that did has its own called for every target.

const FcOwnTick := preload("fc_own_tick.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcSideLoops := preload("fc_side_loops.gd")

## What the walk replaces on the game, the bridge, a player's net and its position's declaration.
const GAME_HOOKS: PackedStringArray = ["unlag_position_at", "unlag_crouch_at", "unlag_position_between",
	"unlag_crouch_between", "ring_feet", "count_shot_rewind"]
const BRIDGE_HOOKS: PackedStringArray = ["shot_feet", "shot_crouch", "_shot_source", "_target_source", "_judged_ease",
	"_count_shot", "_position_wire"]
const NET_HOOKS: PackedStringArray = ["find_var"]
const VAR_HOOKS: PackedStringArray = ["wire_value", "_snap_vector3", "_snap_range", "_extent", "_position_bits"]


static func make() -> Object:
	var out := FcSideLoops.make_native(&"GSSimFcRewind", &"rewind")
	if out != null:
		out.setup(FcOwnTick.native, FcPlayerTunables, _is_stock, _is_plain, GSNetVar.Type.VECTOR3_POSITION)
	return out


## Whether the hooks are the stock bridge's own (null: none is set) and no script changed what they, or the game's rewind, answer.
static func _is_stock(game: Object, bridge: Object) -> bool:
	# Loaded, not preloaded: both scripts reach this one.
	if GSNativeHooks.overridden(game, _sibling("fc_game.gd"), GAME_HOOKS, "shown rows"):
		return false
	if bridge == null:
		return not game.shot_feet_fn.is_valid()
	var base_bridge := _sibling("fc_net_bridge.gd")
	return game.shot_feet_fn == Callable(bridge, &"shot_feet") and game.shot_crouch_fn == Callable(bridge, &"shot_crouch") \
			and _extends(bridge.get_script(), base_bridge) \
			and not GSNativeHooks.overridden(bridge, base_bridge, BRIDGE_HOOKS, "shown rows")


## Whether [param net] and its position's declaration [param spec] (null: not sent) are the stock ones.
static func _is_plain(net: Object, spec: Object) -> bool:
	return not GSNativeHooks.overridden(net, _sibling("fc_player_net.gd"), NET_HOOKS, "shown rows") \
			and (spec == null or not GSNativeHooks.overridden(spec, GSNetVar, VAR_HOOKS, "shown rows"))


static func _sibling(file: String) -> Script:
	return load((FcSideLoops as Script).resource_path.get_base_dir().path_join(file))


static func _extends(script: Script, base: Script) -> bool:
	while script != null and script != base:
		script = script.get_base_script()
	return script != null
