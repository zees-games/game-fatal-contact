extends RefCounted

## The loadouts bots draw from: one `cfg/game/game-fatal-contact/bot_loadout/<id>.yml` profile per kit (a role),
## dealt per life by weight, narrowed by `sv_bot_loadouts` and the bot difficulty. A slot names one weapon
## or a list, the role's pool, of which each life takes one.
## Deterministic: a draw depends only on [member seed], the bot's id and its life count.

const CHANNEL := "arena.bots"
const FcContent := preload("fc_content.gd")

## The profile kind, and the folder under `cfg/game/game-fatal-contact/`.
const KIND := "bot_loadout"
## The cvar word for every enabled profile.
const ALL := "all"

## The loadout slots a profile can fill.
const SLOTS: Array[StringName] = [&"primary", &"secondary", &"melee", &"thrown", &"gear"]
## The slots the default loadout fills, in [method FcContent.default_loadout]'s order.
const DEFAULT_SLOTS: Array[StringName] = [&"melee", &"secondary", &"primary", &"thrown"]

## `sv_bot_loadouts`: "all" (or empty) for every enabled profile, or "id[:weight],..." for only those.
static var mode: String = ALL
## Mixed into every draw's seed; a suite sets it to repeat or vary a run.
static var seed: int = 0
## `sv_bot_regive`: a bot's re-give at each spawn reuses the weapon behaviours its last life held
## (gs-weapon API 56 `GSWeaponArsenal.reuse_behaviours`; the state equals a fresh give's). False builds every one.
static var regive: bool = true
## The gs-weapon API level that has `reuse_behaviours`; below it the cvar does nothing.
const REGIVE_LEVEL := 56
static var regive_supported: bool = GSAddonApi.build_level("gs_weapon") >= REGIVE_LEVEL


## One loaded profile.
class Kit extends RefCounted:
	var id: StringName = &""
	var display_name := ""
	var weight := 1.0
	## Loadout slot -> weapon id; a slot left out keeps the default loadout's.
	var items: Dictionary = {}
	## Loadout slot -> every weapon id it may pick, for the slots that list more than one.
	var pools: Dictionary[StringName, Array] = {}
	## Weapon id -> {mount: attachment id}.
	var attachments: Dictionary = {}
	## Bot difficulties (gs-bot presets) it is dealt at; empty for any.
	var difficulty := PackedStringArray()
	var tags := PackedStringArray()
	## This kit's part of its profile's weight: a profile with pools loads as several kits.
	var share := 1.0


## What a draw gave: the kit and the loadout built from it, already conformed to the owner's rules.
## Both [member loadout] and [member entries] are shared by every bot that draws the same kit
## under the same rules (see [method built_for]): read them, never edit them.
class Draw extends RefCounted:
	var kit: Kit = null
	var loadout: GSLoadout = null
	## [member loadout] resolved by the manager, in give order; read-only.
	var entries: Array[Dictionary] = []


var kits: Array[Kit] = []
var _override: Dictionary = {}
var _override_text := "\u0001"
## Bot id -> lives drawn so far, so each life rolls afresh and a run still repeats.
var _lives: Dictionary = {}
## [kit, schema, catalogue, rules, unrestricted, entitlement ids, default ids] -> [loadout, entries],
## see [method built_for].
var _built: Dictionary = {}


## The profile schema.
static func schema() -> Array:
	return [
		GSProfileSet.field("name", "string", ""),
		GSProfileSet.field("primary", "any", ""),
		GSProfileSet.field("secondary", "any", ""),
		GSProfileSet.field("melee", "any", ""),
		GSProfileSet.field("thrown", "any", ""),
		GSProfileSet.field("gear", "any", ""),
		GSProfileSet.field("attachments", "dict", {}),
		GSProfileSet.field("weight", "float", 1.0, {"min": 0.0}),
		GSProfileSet.field("difficulty", "any", []),
		GSProfileSet.field("tags", "list", []),
		GSProfileSet.field("enabled", "bool", true),
	]


## Loads every enabled profile of [param profiles] (the game's when null). Returns how many loaded.
func load_from(profiles: GSProfileSet = null) -> int:
	if profiles == null:
		profiles = GSProfileSet.create("", "game-fatal-contact", KIND, schema())
	kits.clear()
	_built.clear()
	_override_text = "\u0001"
	var catalogue := FcContent.weapon_catalogue()
	for id in profiles.list_ids():
		var res := profiles.load_profile(id)
		if not res.ok:
			GSLog.warn(CHANNEL, "a bot loadout profile did not load", {"id": id, "error": str(res.error)})
			continue
		var v: Dictionary = (res.value as GSProfile).values
		if not bool(v.get("enabled", true)):
			continue
		var kit := Kit.new()
		kit.id = StringName(id)
		kit.display_name = str(v.get("name", "")) if str(v.get("name", "")) != "" else id
		kit.weight = maxf(float(v.get("weight", 1.0)), 0.0)
		# A weapon this pack does not have leaves the pool; a kit whose gun slot empties is
		# left out, not dealt half empty.
		var lacking := false
		for slot in SLOTS:
			var named := _words(v.get(String(slot), ""))
			var have: Array[StringName] = []
			for word in named:
				var item := StringName(word)
				if slot == &"gear" or catalogue.has(FcContent.Roles.stand_in(item)):
					have.append(item)
			if have.is_empty():
				lacking = lacking or (not named.is_empty() and (slot == &"primary" or slot == &"secondary"))
				continue
			kit.items[slot] = have[0]
			if have.size() > 1:
				kit.pools[slot] = have
		var att: Variant = v.get("attachments", {})
		if att is Dictionary:
			kit.attachments = (att as Dictionary).duplicate(true)
		if lacking:
			GSLog.info(CHANNEL, "a bot loadout names a weapon this pack lacks", {"id": id})
			continue
		kit.difficulty = _words(v.get("difficulty", []))
		kit.tags = _words(v.get("tags", []))
		_load_pooled(kit)
	return kits.size()


## Adds [param kit], or one kit per place in its longest pool, so every pooled weapon is dealt.
func _load_pooled(kit: Kit) -> void:
	var count := 1
	for from: Array in kit.pools.values():
		count = maxi(count, from.size())
	for i in count:
		var out := Kit.new()
		out.id = kit.id
		out.display_name = kit.display_name
		out.share = 1.0 / count
		out.weight = kit.weight * out.share
		out.items = kit.items.duplicate()
		for slot: StringName in kit.pools:
			out.items[slot] = kit.pools[slot][i % kit.pools[slot].size()]
		out.pools = kit.pools
		out.attachments = kit.attachments
		out.difficulty = kit.difficulty
		out.tags = kit.tags
		kits.append(out)


## The cvar text as id -> weight; empty for "all".
static func parse_mode(text: String) -> Dictionary:
	var out := {}
	var t := text.strip_edges()
	if t == "" or t.to_lower() == ALL:
		return out
	for piece in t.split(",", false):
		var parts := piece.strip_edges().split(":")
		var id := parts[0].strip_edges()
		if id == "":
			continue
		var w := 1.0
		if parts.size() > 1 and parts[1].strip_edges().is_valid_float():
			w = maxf(parts[1].strip_edges().to_float(), 0.0)
		out[StringName(id)] = w
	return out


## Draws the next life's kit for bot [param bot_id], by weight; null when nothing can be drawn.
func draw_kit(bot_id: int, difficulty: String = "") -> Kit:
	return GSSimFcTickGame.draw_bot_kit(self, bot_id, difficulty)


## [loadout, entries] of [param kit]: [method _build] and the manager's resolve in give order, made once while the schema, catalogue,
## rules instance, [param key]'s entitlements and default loadout are unchanged. The entries are read-only.
func built_for(kit: Kit, manager: GSLoadoutManager, key: String) -> Array:
	return GSSimFcTickGame.bot_kit_built(self, kit, manager, key)


## How many (kit, rules, entitlements) pairs [method built_for] holds.
func built_count() -> int:
	return _built.size()


## [param kit] over the default loadout, conformed to [param manager]'s schema, the owner's rules and
## [param key]'s entitlements: an unknown or forbidden item falls back to its slot's default.
## Always a new loadout; [method built_for] memoes it.
static func build(kit: Kit, manager: GSLoadoutManager, key: String) -> GSLoadout:
	return _build(kit, manager, manager.entitlements_for(key), FcContent.default_loadout())


static func _build(kit: Kit, manager: GSLoadoutManager, ents: GSLoadoutEntitlements, defaults: Array[StringName]) -> GSLoadout:
	var loadout := GSLoadout.empty(manager.schema.id)
	for i in DEFAULT_SLOTS.size():
		loadout.set_item(DEFAULT_SLOTS[i], defaults[i])
	for slot: StringName in kit.items:
		loadout.set_item(slot, FcContent.Roles.stand_in(kit.items[slot]))
	for c in GSLoadoutValidator.conform(loadout, manager.schema, ents, manager.rules):
		if c.was != &"":
			GSLog.debug(CHANNEL, "a bot loadout item was replaced", {"kit": String(kit.id), "change": str(c)})
	return loadout


## Forgets every bot's life count, so a fresh match deals the same sequence again.
func reset() -> void:
	_lives.clear()


func _refresh_override() -> void:
	if mode == _override_text:
		return
	_override_text = mode
	_override = parse_mode(mode)
	for id: StringName in _override:
		var found := false
		for kit in kits:
			found = found or kit.id == id
		if not found:
			GSLog.warn(CHANNEL, "sv_bot_loadouts names a loadout that does not exist", {"id": String(id)})


static func _words(v: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if v is String or v is StringName:
		for w in str(v).split(",", false):
			if w.strip_edges() != "":
				out.append(w.strip_edges().to_lower())
	elif v is Array or v is PackedStringArray:
		for w in v:
			out.append(str(w).strip_edges().to_lower())
	return out
