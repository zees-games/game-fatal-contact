extends RefCounted
## A converted world's small static props cast no sun shadow: gs-game GSGameShadowRules (API 68) with FC's minimum,
## [constant PROP_SHADOW_MIN]; `cl_prop_shadow_min` overrides it (-1 FC's own, 0 every prop casts). The cascades stay
## `r_sun_shadow_splits`' (fc_client_setup.gd), so FC hands the rules 0 splits.
## Only a drawn world's `Props` are trimmed: gs-props bodies (crates, barrels: cover), players and weapons never are.
## The trim measures world sizes, so it runs once the level is in the tree; gs-map's prop shadow fold (GSMapPropShadow)
## must come after it, or each cell's shadows-only proxy keeps every small prop's shadow. So while the rules are here the
## world is drawn without the fold ([method fold_in_world]) and [method after_attach] trims, then folds.
## Older shells (gs-game under 68) keep gs-map's fold and every prop's shadow.

const FcNewerApi := preload("../game/fc_newer_api.gd")

const RULES_LEVEL := 68
## GSMapPropShadow arrived at gs-map 33.
const FOLD_LEVEL := 33
## Metres: a prop whose longest side is shorter casts no sun shadow (plants, extinguishers, lamp parts, duct bits,
## small boxes). Chairs, barrels and crates are 0.5 m or more and keep theirs: they are cover. Sun casters x 1 cascade,
## headless on 2026-11-30: welcometomexicov6 1696 to 1303, dm-industrial-gamma 2013 to 1452 (1.0 m would cut crates).
const PROP_SHADOW_MIN := 0.5


## Whether this build has the rules.
static func active() -> bool:
	return GSAddonApi.build_level("gs_game") >= RULES_LEVEL


## FC's values into the rules; once, before a map is drawn.
static func set_defaults() -> void:
	if active():
		var _r: Variant = FcNewerApi.call_static(&"GSGameShadowRules", &"set_game_defaults", [PROP_SHADOW_MIN, 0])


## Whether gs-map folds the props' shadows while it draws a world: not while [method after_attach] trims first.
static func fold_in_world() -> bool:
	return not active()


## Trims, then folds, the shadows of every drawn world's `Props` under [param level] (in the tree); how many were cut.
static func after_attach(level: Node) -> int:
	if not active() or level == null or not level.is_inside_tree():
		return 0
	var fold: Script = null
	if DisplayServer.get_name() != "headless" and GSAddonApi.build_level("gs_map") >= FOLD_LEVEL:
		fold = FcNewerApi.script_of(&"GSMapPropShadow")
	var cut := 0
	for props: Node in level.find_children("Props", "Node3D", true, false):
		cut += int(FcNewerApi.call_static(&"GSGameShadowRules", &"trim_props", [props]))
		if fold != null:
			var _proxies: Variant = (fold.new() as Object).call(&"fold", props)
	return cut
