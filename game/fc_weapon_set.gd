extends RefCounted

## Which of the two weapon items are on: modern (fc-weapons) and WW2 (fc-weapons-ww2, optional). The answer is the family's
## item settings: the player's choice (gs-core, level 73), under a server operator's `games.<game>.settings` (read through
## gs-cloud's GSCloudItemSettings where it is installed). The server decides and tells clients in RULES, because a weapon
## travels as an index into the registered set and both ends must hold the same one.

const MODERN_ITEM := "gamemann/fc-weapons"
const WW2_ITEM := "gamemann/fc-weapons-ww2"
const WW2_DIR := "fc_weapons_ww2"
## The key menus, account sync and the operator's file use: the last segment of the game's content id.
const GAME := "game-fatal-contact"
const CLOUD_SCRIPT := "res://addons/gs_cloud/workshop/gs_cloud_item_settings.gd"
const STORE_SCRIPT := "res://addons/gs_core/core/gs_item_settings_store.gd"
const STORE_LEVEL := 73
const RULE_MODERN := "wpn_modern"
const RULE_WW2 := "wpn_ww2"

## This process's server set, fixed at its boot; empty when it serves nothing. Wins, so a listen host's own client
## cannot change what its server registers.
static var served: Dictionary = {}
## What the server this client is on said; empty before joining one.
static var from_server: Dictionary = {}


## The effective pair. WW2 joins when enabled and installed; "replace" turns modern off; never neither.
static func pick(modern_enabled: bool, ww2_enabled: bool, replace: bool, installed: bool) -> Dictionary:
	var ww2 := ww2_enabled and installed
	var modern := modern_enabled and not (ww2 and replace)
	return {"modern": modern or not ww2, "ww2": ww2}


## The pair to register; [param listed] is WW2 opted in by config or subscription, [param installed] whether it can be
## loaded.
static func choice(listed: bool, installed: bool) -> Dictionary:
	var told := served if not served.is_empty() else from_server

	if not told.is_empty():
		return {"modern": bool(told["modern"]), "ww2": bool(told["ww2"]) and installed}

	var mode_field: Array[Dictionary] = [{"name": "weapons_mode", "type": "string", "default": "add", "enum": ["add", "replace"]}]
	var modern := _effective(MODERN_ITEM, [], true)
	var ww2 := _effective(WW2_ITEM, mode_field, listed)

	return pick(bool(modern["enabled"]), bool(ww2["enabled"]), str((ww2["values"] as Dictionary).get("weapons_mode", "add")) == "replace", installed)


## The RULES keys for [param applied], the pair a server registered.
# hot-script: rules runs when a weapon, its art or its effects are built, picked or used. Per-tick work here: WRITE IT IN RUST.
static func rules(applied: Dictionary) -> Dictionary:
	if applied.is_empty():
		return {}
	return {RULE_MODERN: 1.0 if applied["modern"] else 0.0, RULE_WW2: 1.0 if applied["ww2"] else 0.0}


## The pair a RULES message names, or empty when it names none.
static func from_rules(told: Dictionary) -> Dictionary:
	if not told.has(RULE_WW2):
		return {}
	return {"modern": float(told.get(RULE_MODERN, 1.0)) > 0.5, "ww2": float(told[RULE_WW2]) > 0.5}


## `{enabled, values}` for one item, asked only where this machine's own choice counts (solo and offline), so an item kept
## to some servers is off here. The operator's word stands over that. Both scripts are loaded by path: an older gs-core or no gs-cloud must still run.
static func _effective(content_id: String, fields: Array[Dictionary], default_enabled: bool) -> Dictionary:
	if GSAddonApi.build_level("gs_core") < STORE_LEVEL or not ResourceLoader.exists(STORE_SCRIPT):
		return {"enabled": default_enabled, "values": {}}

	var store: GDScript = load(STORE_SCRIPT)
	var stored: Dictionary = store.call("entry", GAME, content_id)
	# Older gs-core has no per-server choice.
	var here: bool = not store.has_method(&"on_for_server") or bool(store.call("on_for_server", stored.get("servers"), ""))

	if ResourceLoader.exists(CLOUD_SCRIPT):
		var cloud: GDScript = load(CLOUD_SCRIPT)

		if cloud != null:
			var got: Dictionary = cloud.call("effective", GAME, content_id, fields, default_enabled)
			var locked: Dictionary = got.get("locked", {})
			if not here and not bool(locked.get("enabled", false)):
				got["enabled"] = false
			return got

	if not here:
		return {"enabled": false, "values": stored.get("values", {})}

	var enabled: Variant = stored.get("enabled")

	return {"enabled": enabled if enabled is bool else default_enabled, "values": stored.get("values", {})}
