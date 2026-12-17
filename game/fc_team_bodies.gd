extends RefCounted

## FC's team avatars: in a team mode every player on a side is drawn as that side's own body (gs-player-char's registered bodies, `GSHumanoidAssets.register_body`), tinted the side's colour.
## A free-for-all has no sides, so there each player is dealt one of the registered bodies by id (alternating, the same on every machine) with no tint, unless the player's own look is a choice and not the stock one; the client config `ffa_bodies` = 0 turns that off.
## The bodies are other people's art prepared on the kit rig (gs-player-char docs/avatar-prep.md) and are not in this repository: they come from the fc-player-classes pack (a store entry in content.lock.json, fetched into `res://assets/team_bodies` by `./fetch-content.sh`/gs-bootstrap). Each is a `<id>.glb` (web builds take the `<id>.webp.glb` the pack ships for them) in one of [member FcConfig.team_body_dirs], registered the first time a look asks. A side whose body is missing, the client config `team_bodies` empty, or the server's `team_avatars` rule at 0 draw each player's own look ([method FcAvatars.look_of]), the library people.
## Static, like the name tags' rules: the client follows the server's rules and sides once a frame ([method follow]) and every look built after asks here, the own view's arms and the portraits included.

const FcAvatars := preload("fc_avatars.gd")
const FcNewerApi := preload("fc_newer_api.gd")

## The gs-player-char level with registered bodies and the team tint. Below it (the shell's older gs-player-char)
## nobody wears a team body and every side keeps its own looks.
const BODIES_LEVEL := 26

const CHANNEL := &"arena.team_bodies"
## How far registered bodies' standing clips are stood up from the kit's bent knees (gs-player-char's default 1.0 locks the legs straight).
const REGISTERED_STAND := 0.85

## The pack the bodies come from and the folder a client mounts it in. A desktop checkout has the files fetched into `res://assets/team_bodies` (content.lock.json); the packed game, the web build and
## the shell have no such folder (the pack leaves `team_bodies` out), so [method _fetch_pack] fetches this pack through gs-cloud at runtime. Keep [constant PACK_VERSION] equal to the content.lock.json
## pin (headless_presentation checks it).
const PACK_ID := &"gamemann/fc-player-classes"
const PACK_VERSION := "0.1.1"
const PACK_MOUNT := "res://gs_cloud/gamemann/fc-player-classes/" + PACK_VERSION

## The server rules that bind a registered body to the first and second playing side (the app's
## `team:<body>:a` / `team:<body>:b` avatar slots); -1 keeps the config order.
const SIDE_RULES: PackedStringArray = ["team_body_a", "team_body_b"]

## Who made each team body, for the Credits page ([method FcMenus.add_pages]): body id -> lines.
## Both are CC BY 4.0 from Sketchfab, which requires the credit wherever the art is shown. The
## SWAT model is built from other people's CC BY parts, and each of those is credited too.
const CREDITS := {
	&"fc_military": [
		"\"Game Ready Military Character\" by jayb3e (sketchfab.com/jayb3e), CC BY 4.0, via Sketchfab.",
	],
	&"fc_swat": [
		"\"S.W.A.T. Operator - 4k Followers Special Remaster\" by SpatialNeglect (sketchfab.com/jeandiz), CC BY 4.0, via Sketchfab.",
		"Built from CC BY 4.0 parts by bobeer (gloves), VassKacsoHunor (night-vision goggles), Simon Coenen (helmet), Bzovius (uniform), Albin (boots), Shedmon (balaclava) and h1ggs (KRSV Vector).",
	],
}

## Whether the server forces the team bodies (its `team_avatars` rule, `fc_team_avatars`).
static var forced := true
## Whether this is a free-for-all dealing the registered bodies out by player id (the `ffa_bodies` config, the `team_avatars` rule, a mode with no sides).
static var _ffa := false
## Player id -> [avatar instance id, whether that avatar is the player's own choice and not the stock one], so the comparison runs once per avatar.
static var _explicit: Dictionary = {}
## Team id -> [body id, side colour] for the sides that have a registered body; empty off a team mode.
static var _sides: Dictionary = {}
## The body list and directories the last registration was for, and what it registered, in team order.
static var _registered_for := ""
static var _bodies: Array[StringName] = []
## Changes whenever what a team look depends on changed, so a drawn body knows to be rebuilt.
static var version := 0
## Whether the runtime fetch of the pack was started (once per process; a failure is logged and the sides keep their looks).
static var _fetch_started := false
## The tint followed from the server's `team_tint` rule; gs-player-char's `GSHumanoidAssets.team_tint` follows it.
static var _tint := 0.35


## Registers the bodies [param ids] names (comma list, one per side in team order; an empty entry
## leaves that side its own looks) from the first of [param dirs] (comma list) holding `<id>.glb`.
## Returns the ids it registered; a missing file is logged once and that side falls back.
static func register(ids: String, dirs: String) -> Array[StringName]:
	dirs = dirs + "," + PACK_MOUNT
	var key := ids + "|" + dirs
	if key == _registered_for:
		return _bodies
	_registered_for = key
	_bodies.clear()
	# Knees keep some of the kit's bend: the full stand-up (1.0) drew every carrying soldier on locked straight legs (FC carry judge).
	if has_bodies():
		FcNewerApi.script_of(&"GSHumanoidAssets").set(&"registered_stand", REGISTERED_STAND)
	for raw in ids.split(","):
		var id := StringName(raw.strip_edges())
		if id == &"":
			_bodies.append(&"")
			continue
		var path := _find(String(id), dirs, OS.has_feature("web"))
		if path == "":
			GSLog.warn(CHANNEL, "team body not found; that side wears its own looks", {"id": String(id), "dirs": dirs})
			_bodies.append(&"")
			continue
		_bodies.append(id if has_bodies() and bool(FcNewerApi.call_static(&"GSHumanoidAssets", &"register_body", [id, path])) else &"")
	version += 1
	if _bodies.has(&"") and _wants_any(ids):
		_fetch_pack()
	return _bodies


static func _wants_any(ids: String) -> bool:
	for raw in ids.split(","):
		if raw.strip_edges() != "":
			return true
	return false


## Fetches and mounts the fc-player-classes pack through gs-cloud when a wanted body was not found on disk, then
## registers again. Never refuses: no gs-cloud client, an offline origin or an old pack leave each side its own looks.
static func _fetch_pack() -> void:
	if _fetch_started or not has_bodies():
		return
	var cloud: Object = GSRegistry.get_service(&"gs_cloud_client")
	if cloud == null or not cloud.has_method(&"ensure"):
		return
	_fetch_started = true
	var result: Variant = await cloud.call(&"ensure", PACK_ID, PACK_VERSION)
	if result is GSResult and (result as GSResult).ok:
		_registered_for = ""
		version += 1
	else:
		GSLog.warn(CHANNEL, "the team bodies pack could not be fetched; the sides wear their own looks", {"pack": "%s@%s" % [PACK_ID, PACK_VERSION], "why": str(result)})


## The gs-player-char level whose registered bodies take an atlas mip bias (`GSHumanoidAssets.set_atlas_mip_bias`).
const ATLAS_BIAS_LEVEL := 110
## GameSpice FX's per-quality viewport mip bias (`GSFxGraphics.TEXTURE_BIAS`), used when the class is missing.
const TEXTURE_BIAS_FALLBACK := [1.5, 0.75, 0.0, -0.25]


## The mip bias a team body's atlas takes against the viewport's: minus whatever blur the texture quality and the
## player's own `mip_bias` add (never sharper than the viewport at 0 or below). The bodies pack parts in 128 px tiles, so
## the low tier's +1.5 mips sampled the neighbouring tiles: a pale face, a white eye band and a pink collar V (FC low-tier
## judge, 2026-12-17). [param biased] is false where the renderer ignores the viewport's bias (compatibility, every web client).
static func atlas_counter_bias(texture_quality: int, user_bias: float, biased: bool) -> float:
	if not biased:
		return 0.0
	var table: Array = TEXTURE_BIAS_FALLBACK
	var fx := FcNewerApi.script_of(&"GSFxGraphics")
	if fx != null and fx.get_script_constant_map().has("TEXTURE_BIAS"):
		table = fx.get_script_constant_map()["TEXTURE_BIAS"]
	return -maxf(user_bias + float(table[clampi(texture_quality, 0, table.size() - 1)]), 0.0)


## Pushes [method atlas_counter_bias] for [param settings]' `texture_quality` and `mip_bias` to gs-player-char (from
## [constant ATLAS_BIAS_LEVEL]; an older build keeps the blur). Called when either setting changes.
static func follow_texture_quality(settings: Object) -> void:
	if settings == null or GSAddonApi.build_level("gs_player_char") < ATLAS_BIAS_LEVEL:
		return
	var biased := RenderingServer.get_current_rendering_method() != "gl_compatibility"
	var bias := atlas_counter_bias(int(settings.call(&"get_int", &"texture_quality", 3)), float(settings.call(&"get_float", &"mip_bias", 0.0)), biased)
	FcNewerApi.call_static(&"GSHumanoidAssets", &"set_atlas_mip_bias", [bias])


## Whether this build's gs-player-char draws registered bodies ([constant BODIES_LEVEL]).
static func has_bodies() -> bool:
	return GSAddonApi.build_level("gs_player_char") >= BODIES_LEVEL


## The file names a body may have, best first: a web build prefers the pack's WebP-texture body
## (fc-player-classes `model.web_file`, `<id>.webp.glb`), every build falls back to `<id>.glb`.
static func file_names(id: String, web: bool) -> PackedStringArray:
	return PackedStringArray([id + ".webp.glb", id + ".glb"]) if web else PackedStringArray([id + ".glb"])


## The first `<dir>/<file>` of [method file_names] that exists, searching the directories in order, else "".
static func _find(id: String, dirs: String, web := false) -> String:
	for raw in dirs.split(",", false):
		var dir := raw.strip_edges()
		if dir == "":
			continue
		for file in file_names(id, web):
			var path := dir.path_join(file)
			if FileAccess.file_exists(path):
				return path
	return ""


## Follows [param game]'s rules and sides; called once a frame by the client. Cheap when nothing changed.
static func follow(game: Object) -> void:
	if game == null:
		return
	var config: Variant = game.get(&"config")
	if config != null:
		var _ids := register(String(config.get(&"team_bodies")), String(config.get(&"team_body_dirs")))
	var on := float(game.call(&"rule", "team_avatars")) != 0.0
	var tint := float(game.call(&"rule", "team_tint"))
	var sides := {}
	var ffa := false
	var shown: Variant = game.call(&"displayed_mode")
	if on and shown != null and bool(shown.call(&"is_team_mode")):
		var at := 0
		for t in game.call(&"teams"):
			if t.is_spectator:
				continue
			var pick := _pick(game, at)
			if pick < _bodies.size() and _bodies[pick] != &"":
				sides[t.id] = [_bodies[pick], t.colour]
			at += 1
	elif on and shown != null and config != null and int(config.get(&"ffa_bodies")) != 0 and not _available().is_empty():
		# No sides: the bodies keep their own colours (the tint is global, so it goes to 0 for everybody).
		ffa = true
		tint = 0.0
	if on != forced or not is_equal_approx(tint, _tint) or sides != _sides or ffa != _ffa:
		forced = on
		_tint = tint
		_ffa = ffa
		if has_bodies():
			FcNewerApi.script_of(&"GSHumanoidAssets").set(&"team_tint", tint)
		_sides = sides
		version += 1


## Which registered body (index into the config's `team_bodies`) the [param at]th playing side wears: the server's `team_body_a` / `team_body_b` rule when the app's avatars settings bound one
## (`FcAppWiring`), else the side's own place in the list. A rule past the list is logged by the server when it is set and draws the side's own looks here.
static func _pick(game: Object, at: int) -> int:
	if at < SIDE_RULES.size():
		var bound := int(float(game.call(&"rule", SIDE_RULES[at])))
		if bound >= 0:
			return bound
	return at


## The registered bodies that loaded, in config order.
static func _available() -> Array[StringName]:
	var out: Array[StringName] = []
	for id in _bodies:
		if id != &"":
			out.append(id)
	return out


## The body a free-for-all player is dealt: alternating along the registered bodies by player id (consecutive on a server, so neighbours differ).
static func ffa_body_for(player_id: int) -> StringName:
	var have := _available()
	return &"" if have.is_empty() else have[absi(player_id) % have.size()]


## Whether [param avatar] is something the player chose rather than the stock look of their key.
static func is_explicit(player_id: int, avatar: GSAvatar) -> bool:
	if avatar == null:
		return false
	var known: Variant = _explicit.get(player_id)
	if known != null and int(known[0]) == avatar.get_instance_id():
		return bool(known[1])
	var stock := FcAvatars.stock_avatar(look_key(player_id))
	var same := true
	for slot in [FcAvatars.SLOT_BODY, FcAvatars.SLOT_HEAD, FcAvatars.SLOT_CREST]:
		if avatar.part_in(slot) != stock.part_in(slot) or (avatar.has_slot(slot) and avatar.colour_of(slot, 0) != stock.colour_of(slot, 0)):
			same = false
			break
	_explicit[player_id] = [avatar.get_instance_id(), not same]
	return not same


## The registered body [param team] wears, or &"" for its own looks. In a free-for-all [param player_id] picks it
## (and a player whose [param avatar] is their own choice keeps it).
static func body_of(team: int, player_id := 0, avatar: GSAvatar = null) -> StringName:
	if not forced:
		return &""
	if _ffa:
		return &"" if is_explicit(player_id, avatar) else ffa_body_for(player_id)
	return _sides[team][0] if _sides.has(team) else &""


## The key a player's drawn look is cached under.
static func look_key(player_id: int) -> StringName:
	return StringName("arena-player-%08d" % player_id)


## What [param team]'s players wear, as a key a drawn body compares: "" for their own looks, else the body,
## the side's colour and the tint (each one material, so any change is a rebuild).
static func wear_key(team: int, player_id := 0, avatar: GSAvatar = null) -> String:
	var body := body_of(team, player_id, avatar)
	if body == &"":
		return ""
	if _ffa:
		return "%s|ffa" % body
	return "%s|%s|%.3f" % [body, (_sides[team][1] as Color).to_html(), _tint]


## [param avatar]'s look ([method FcAvatars.look_of]), worn as [param team]'s body in its colour when
## that side has one: the face, hair and trousers stay the player's, only the body and the top are the side's.
## [param player_id] is who it is, for a free-for-all's deal.
static func look_of(avatar: GSAvatar, player_key: StringName, team: int, player_id := 0) -> GSHumanoidLook:
	var look := FcAvatars.look_of(avatar, player_key)
	var body := body_of(team, player_id, avatar)
	if body == &"" or not has_bodies() or not (FcNewerApi.script_of(&"GSHumanoidLook").get(&"registered") as Dictionary).has(body):
		return look
	look.body = body
	look.top = Color.WHITE if _ffa else _sides[team][1]
	return look
