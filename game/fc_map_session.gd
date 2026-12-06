extends GSMapSession

## Small props' sun shadows trimmed, then folded, once a listen server's level is in the tree.
const _PropShadows := preload("../maps/fc_prop_shadows.gd")

const FcGame := preload("fc_game.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMaps := preload("fc_maps.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcMode := preload("fc_mode.gd")
const FcModes := preload("fc_modes.gd")
const FcHostStages := preload("fc_host_stages.gd")

## A [GSMapSession] whose maps are built rather than loaded.
##
## [b]gs-map assumes a map is a scene, and this game's maps are not.[/b]
## [method GSMapSession.change_to_map] calls [GSMapLoader], which `load()`s
## [member GSMapDef.scene_path] and casts the result to a [PackedScene] — and Fatal Contact
## map's "scene path" names [code]fc_map.gd[/code], the script that produces it. Cast
## a [GDScript] to a [PackedScene] and you get null, and the next line calls
## `instantiate()` on it.
##
## So the load half is overridden and [b]nothing else is[/b]. The catalogue, the
## rotation and its cooldown, the map time limit, rock-the-vote, the extension rules,
## and the whole [GSMapSyncHost] announce/wait/swap protocol all sit on top of this
## unchanged, because none of them ever opens a scene: they work on an id and a version.
##
## [b]The delivered path is kept, not removed.[/b] A map with a
## [member GSMapDef.content_id] is content gs-cloud fetches and mounts, and there is
## no reason this game could not have one — so a non-local map falls through to
## [method GSMapSession.change_to_map] with `super`. The override is for the built-ins,
## which is exactly the set [method FcMap.by_id] knows how to make.
##
## [codeblock]
## var session := FcMapSession.new()
## session.game = arena_game
## session.catalogue = FcMaps.catalogue()
## add_child(session)
## await session.change_to(&"dm_atrium")
## [/codeblock]

## Log channel. Deliberately not named CHANNEL: [GSMapSession] already declares one
## and GDScript refuses a constant that shadows a parent's.
const LOG_CHANNEL := "arena.map.session"

## The game whose world is replaced. Required.
##
## Assigned rather than resolved through a [GSNodeRef] because this is not a component
## a host wires into an arbitrary scene: an [FcMapSession] with no [FcGame] has
## nothing to do at all, and a null here should fail at the change rather than resolve
## to some other node that happens to be in the right place.
var game: FcGame = null

## The mode to switch to along with the map, when the map names one.
##
## Read out of [code]GSMapDef.meta.mode[/code], which is how a rotation entry says
## "play team deathmatch on this one". Null means keep the mode that is running.
var mode_from_meta: bool = true

## The mode running before a rotation profile (`GSMapDef.profile.mode`) changed it, put back on the
## next map that names none. Null when no profile map is playing or an operator chose the mode since.
var _base_mode: FcMode = null
var _profile_moded: bool = false

## The mode an operator set with `fc_mode` that is not playing yet: the next map change plays it (on a map that
## can host it) ahead of any profile, then it is the server's mode and this goes back to null.
var pending_mode: FcMode = null
var _warned: Dictionary = {}


func change_to_map(map: GSMapDef) -> GSResult:
	if map == null:
		return GSResult.fail(GSError.CODE_INVALID, "No map.")

	if FcMaps.is_delivered(map):
		# One of this game's delivered maps: a pack of data, not a scene. Fetched and
		# registered here, then built by `FcMap.by_id` below like any import.
		FcHostStages.mark("session: mount")
		var mounted: GSResult = await _mount_delivered(map)
		FcHostStages.mark("session: mounted")

		if not mounted.ok:
			return mounted
	elif not map.is_local():
		# Delivered content. gs-cloud fetches it, gs-map mounts it, and the base
		# class does the rest — there is nothing arena-specific about a map that
		# really is a scene.
		return await super.change_to_map(map)

	if game == null:
		return GSResult.fail(
			GSError.CODE_STATE,
			"This map session has no FcGame to change.",
			String(map.id)
		)

	if _built_on_already(map):
		return _adopt_built_world(map)

	# The swap respawns everybody, and the map sync's last peer report lands in the idle frame:
	# on a server the swap itself waits for the next tick (gs_tick_gate.gd).
	await game.tick_gate.reached()
	FcHostStages.mark("session: tick gate")

	if changing_now:
		return GSResult.fail(
			GSError.CODE_STATE,
			"A map change is already in progress.",
			String(map.id)
		)

	var built: FcMap = FcMap.by_id(map.id)
	FcHostStages.mark("session: FcMap.by_id built")

	if built == null:
		return GSResult.fail(
			GSError.CODE_IO,
			"The catalogue names a map FcMap cannot build.",
			String(map.id)
		)

	var wanted := _mode_for(map)

	# What will actually be played here, which is NOT the same question. `wanted` is
	# only ever set when the map def names a mode, and no map in this game does — so
	# for as long as the check below read `wanted`, it was guarding a case that never
	# arose while the case that did arise walked straight past it.
	var playing := _mode_after(map)

	if playing != null and not FcMaps.supports_mode(map, playing):
		# Refused rather than warned. A team mode on a map with no tagged spawns puts
		# both sides in one pool, which on a symmetric map means spawning in the enemy
		# base about half the time — and it reads as a spawn-selection bug for as long
		# as anybody is prepared to look at it.
		return GSResult.fail(
			GSError.CODE_INVALID,
			"That map does not list this mode, so it cannot host it.",
			"%s / %s" % [String(map.id), String(playing.id)]
		)

	return _swap_to(map, built, wanted)


func _adopt_built_world(map: GSMapDef) -> GSResult:
	# The teardown and rebuild of an identical world was the longest frame of a sim host's join.
	current = map
	rotation.note_played(map.id)
	time_limit.start(float(map.expected_seconds) * 3.0 if map.expected_seconds > 0 else -1.0)
	GSLog.info(LOG_CHANNEL, "the announced map is the one this client was set up on", {
		"map": String(map.id),
	})
	changed_world()
	return GSResult.success(world)


## Tears the old world down and builds the new one; the checks have all passed by here.
func _swap_to(map: GSMapDef, built: FcMap, wanted: FcMode) -> GSResult:
	changing_now = true

	var previous := current
	var previous_mode: FcMode = game.mode

	# Before anything is torn down, exactly as the base class does it: this is what a
	# netcode listens to so it can stop replicating entities that are about to be
	# freed, and a renderer listens to so it can drop the meshes it is drawing.
	changing.emit(previous, map)

	var changed := game.change_map(built, wanted)
	FcHostStages.mark("session: game.change_map done")

	if not changed.ok:
		changing_now = false
		change_failed.emit(map, changed.error.message)
		return changed

	# The visible half, and only where there is one. A dedicated server has no
	# `world_ref` and needs no meshes; a client and a listen server do, and the meshes
	# come from the same box list the collision does — which is the invariant this
	# whole project is arranged around.
	var world_result := _swap_world(built, map)

	if not world_result.ok:
		changing_now = false
		change_failed.emit(map, world_result.error.message)
		return world_result

	current = map
	_note_profile_mode(map, previous_mode, wanted)

	# No zones. gs-timer is not in this game; an arena map's "zones" are its spawn
	# points, and those come from FcMap with the geometry.
	zones_json = ""

	rotation.note_played(map.id)

	time_limit.start(
		float(map.expected_seconds) * 3.0 if map.expected_seconds > 0 else -1.0
	)

	changing_now = false

	GSLog.info(LOG_CHANNEL, "arena map built", {
		"map": String(map.id),
		"mode": String(wanted.id) if wanted != null else "unchanged",
		"boxes": built.boxes.size(),
	})

	changed_world()
	FcHostStages.mark("session: changed emitted")

	return GSResult.success(world)


## A client's first announcement naming the local map its game was set up on, with no mode of its own:
## nothing changes. Delivered maps are excluded, since the pack can be a different version of the id.
func _built_on_already(map: GSMapDef) -> bool:
	return (
		current == null and not game.is_authority and map.is_local()
		and game.map != null and game.map.id == map.id and pending_mode == null and _mode_for(map) == null
	)


## Fetches a delivered map's pack, if it is not mounted yet, and gives `FcImportedMaps`
## its directory, so `FcMap.by_id` builds the map from the mounted manifest.
##
## [b]Here, at the change, on both ends.[/b] The server reaches it from the sync host after
## announcing (the peers fetch in parallel), and a client from `GSMapSyncClient`'s load,
## after its own fetch — so the second `ensure` is the content client's no-op for a pack it
## has. Not at boot: these packs are megabytes each and most are never played in a session.
##
## With no content client (`ensure_content` answers false), the mount is used if it is
## already on the disk — a suite's stand-in, or a pack an earlier run left — and the change
## is refused naming the pack if it is not. A pack whose manifest is not
## `"kind": "arena"` is refused, warned about once, and leaves the catalogue.
func _mount_delivered(map: GSMapDef) -> GSResult:
	return await FcMaps.mount_delivered(map, loader, catalogue)


## Replaces the meshes, where this deployment draws any.
##
## [b]`free()`, not `queue_free()`.[/b] The new world is added in this same call and a
## deferred free leaves both in the tree for a frame — two maps' worth of static bodies
## in one physics space, and any group lookup finding whichever it reached first. The
## base class says the same thing at its own teardown.
func _swap_world(built: FcMap, def: GSMapDef) -> GSResult:
	if world_ref == null:
		# Nothing draws here. Not a failure: it is what a dedicated server looks like,
		# and `FcGame.change_map` has already replaced everything that matters.
		return GSResult.success(null)

	var resolved := _resolve_world_parent()

	if not resolved.ok:
		return resolved

	var parent: Node = resolved.value

	if world != null and is_instance_valid(world):
		world.get_parent().remove_child(world)
		world.free()

	world = built.to_scene()
	world.name = "Map_" + String(def.id)
	parent.add_child(world)
	var _cut := _PropShadows.after_attach(world)

	return GSResult.success(world)


## Emits [signal GSMapSession.changed] with what this session actually built.
##
## A method rather than the emit inline, because `world` is legitimately null on a
## dedicated server and a listener that assumed otherwise would break on the deployment
## shape that matters most.
func changed_world() -> void:
	changed.emit(current, world)


## The mode a map def asks for, or null to keep the current one.
## The mode that will be played on [param map] once the change is done.
##
## The map's own when it names one, and otherwise the one already running — because
## changing the map does not change the mode, and "which mode is this map about to
## have to host" is the only form of the question worth refusing on.
##
## [b]Separate from [method _mode_for] deliberately.[/b] That one answers "what should
## this change set the mode to", and null there means "leave it alone" rather than
## "there is no mode". Reading it as the second was how a free-for-all-only map could
## be rotated into the middle of a team game with nothing said.
func _mode_after(map: GSMapDef) -> FcMode:
	var named := _mode_for(map)

	if named != null:
		return named

	return game.mode if game != null else null


## [method _mode_after] for the director's rotation filter: a map whose profile names a mode it hosts stays in.
func mode_after(map: GSMapDef) -> FcMode:
	return _mode_after(map) if map != null else null


func _mode_for(map: GSMapDef) -> FcMode:
	if pending_mode != null:
		if FcMaps.supports_mode(map, pending_mode):
			return pending_mode
		_warn_once("pending/%s/%s" % [String(map.id), String(pending_mode.id)],
			"fc_mode names a mode this map cannot host; it waits for a map that can",
			{"map": String(map.id), "mode": String(pending_mode.id)})

	if not mode_from_meta:
		return null

	var from_profile := _profile_mode(map)
	if from_profile != "":
		var picked := FcModes.by_id(StringName(from_profile))
		if picked != null and FcMaps.supports_mode(map, picked):
			return picked
		_warn_once("%s/%s" % [String(map.id), from_profile],
			"a rotation profile names a mode this map cannot host; the current mode stays",
			{"map": String(map.id), "mode": from_profile, "known": picked != null})
		return null

	if String(map.meta.get("mode", "")) == "" and _profile_moded and _base_mode != null:
		# The previous map's profile changed the mode; this map names none, so the server's own comes back.
		return _base_mode if FcMaps.supports_mode(map, _base_mode) else null

	var wanted := String(map.meta.get("mode", ""))

	if wanted == "":
		return null

	var found := FcModes.by_id(StringName(wanted))

	if found == null:
		GSLog.warn(LOG_CHANNEL, "a map names a mode that does not exist", {
			"map": String(map.id), "mode": wanted
		})

	return found


## The mode id the rotation's profile names for [param map], or "". Read through `get` so a gs-map
## without [code]GSMapDef.profile[/code] still loads.
static func _profile_mode(map: GSMapDef) -> String:
	var prof: Variant = map.get(&"profile")
	if prof is Dictionary:
		return String((prof as Dictionary).get("mode", ""))
	return ""


func _note_profile_mode(map: GSMapDef, before: FcMode, applied: FcMode) -> void:
	if pending_mode != null and applied == pending_mode:
		pending_mode = null
		forget_profile_mode()
		return
	if applied != null and _profile_mode(map) != "" and applied.id == StringName(_profile_mode(map)):
		if not _profile_moded:
			_base_mode = before
			_profile_moded = true
		return
	_profile_moded = false
	_base_mode = null


## `fc_mode` chose [param mode] while it could not be played at once: the next map change plays it.
func want_mode(mode: FcMode) -> void:
	pending_mode = mode


## An operator set the mode (`fc_mode`): it is the server's mode now, not a profile's to undo.
func forget_profile_mode() -> void:
	_profile_moded = false
	_base_mode = null


func _warn_once(key: String, message: String, fields: Dictionary) -> void:
	if not _warned.has(key):
		_warned[key] = true
		GSLog.warn(LOG_CHANNEL, message, fields)
