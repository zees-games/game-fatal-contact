extends RefCounted

## Which of the two weapon items are on: modern (fc-weapons) and WW2 (fc-weapons-ww2, optional). The player's choice is
## gs-core's item settings store (level 73); an operator's `weapons.modern` / `weapons.ww2` / `weapons.ww2_mode`
## (cfg/addons/game_fatal_contact_weapons) wins over it. The server decides and tells clients in RULES, because a weapon
## travels as an index into the registered set and both ends must hold the same one.

const MODERN_ITEM := "gamemann/fc-weapons"
const WW2_ITEM := "gamemann/fc-weapons-ww2"
const WW2_DIR := "fc_weapons_ww2"
## The names this game has had on the site; the first with a stored entry is the one read.
const GAME_KEYS: Array[String] = ["fatal-contact", "fatalcontact", "arena", "game-fatal-contact"]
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


## The pair to register, against the weapon [param config]; [param listed] is WW2 opted in by config or subscription,
## [param installed] whether it can be loaded.
static func choice(config: Dictionary, listed: bool, installed: bool) -> Dictionary:
	var told := served if not served.is_empty() else from_server

	if not told.is_empty():
		return {"modern": bool(told["modern"]), "ww2": bool(told["ww2"]) and installed}

	var modern := _stored(MODERN_ITEM)
	var ww2 := _stored(WW2_ITEM)
	var operator: Dictionary = config.get("weapons", {})
	var mode := str(operator.get("ww2_mode", ""))

	if mode == "":
		mode = str((ww2.get("values", {}) as Dictionary).get("weapons_mode", "add"))

	return pick(
		_flag(operator.get("modern", ""), modern.get("enabled"), true),
		_flag(operator.get("ww2", ""), ww2.get("enabled"), listed),
		mode == "replace",
		installed,
	)


## The RULES keys for [param applied], the pair a server registered.
static func rules(applied: Dictionary) -> Dictionary:
	if applied.is_empty():
		return {}
	return {RULE_MODERN: 1.0 if applied["modern"] else 0.0, RULE_WW2: 1.0 if applied["ww2"] else 0.0}


## The pair a RULES message names, or empty when it names none.
static func from_rules(told: Dictionary) -> Dictionary:
	if not told.has(RULE_WW2):
		return {}
	return {"modern": float(told.get(RULE_MODERN, 1.0)) > 0.5, "ww2": float(told[RULE_WW2]) > 0.5}


static func _flag(operator: Variant, player: Variant, fallback: bool) -> bool:
	match str(operator).to_lower():
		"true", "on", "1":
			return true
		"false", "off", "0":
			return false
	return player if player is bool else fallback


static func _stored(content_id: String) -> Dictionary:
	if GSAddonApi.build_level("gs_core") < STORE_LEVEL or not ResourceLoader.exists(STORE_SCRIPT):
		return {}

	var store: GDScript = load(STORE_SCRIPT)

	for game in GAME_KEYS:
		var found: Dictionary = store.call("entry", game, content_id)

		if found.get("enabled") != null or not (found.get("values", {}) as Dictionary).is_empty():
			return found

	return {}
