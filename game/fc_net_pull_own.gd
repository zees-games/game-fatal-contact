extends RefCounted
## The whole [method FcPlayerNet.pull] of the player a client predicts, in one gs-sim call ([code]GSSimOwnPull.run[/code], gs-sim API 185):
## movement with its hold, weapon, exact copy and the rest, to the bit. gs-sim decides which nets it takes; this only makes it.

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNetPullNative := preload("fc_net_pull_native.gd")
const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")

## A net whose script overrides one of these pulls through the script, so the override runs.
const HOOKS: PackedStringArray = ["_pull_rest", "_pull_exact", "_pull_owner_extras", "_server_owned", "_hold_subquantum"]

## gs-sim's [code]GSSimOwnPull[/code]; null where the library has no [code]run[/code] (the script pulls).
static var native: Object = setup()


## Makes it, once: which nets pull as the stock one does, and the switches it stands aside for (a recording's laps are per part).
static func setup() -> Object:
	if not (ClassDB.class_exists(&"GSSimOwnPull") and ClassDB.class_has_method(&"GSSimOwnPull", &"run")):
		return null
	var out: Object = ClassDB.instantiate(&"GSSimOwnPull")
	var here := (FcFrameProbe as Script).resource_path.get_base_dir()
	# Loaded when first asked, not preloaded: the net's script reaches this one.
	out.setup(func(net: Object) -> bool: return not GSNativeHooks.overridden(net, load(here.path_join("fc_player_net.gd")), HOOKS, "own net pull"),
		FcNetPullWeapons.fitted_code)
	out.gate(FcFrameProbe, &"fine", false)
	out.gate(FcNetPullNative, &"enabled", true)
	out.gate(FcNetPullWeapons, &"weapons_enabled", true)
	out.gate(FcNetPullWeapons, &"content_enabled", true)
	return out
