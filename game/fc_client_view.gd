extends "fc_client_loadout.gd"

const KillPovView := preload("fc_kill_pov_view.gd")
## Helpers of [FcClient] that touch only its state, split out so the client file stays under the size gate.

const FcAttach := preload("fc_attach.gd")
const FcAttachPanel := preload("fc_attach_panel.gd")
const FcSourceInstall := preload("fc_source_install.gd")
const FcMapPredownload := preload("fc_map_predownload.gd")
const FcMenuChoice := preload("fc_menu_choice.gd")
const FcMatchText := preload("fc_match_text.gd")
const FcDropPaths := preload("fc_drop_paths.gd")

## The attachments menu, built on the first press of its key (see [method open_attachments]).
var attach_panel: FcAttachPanel = null


## The figure an avatar action plays on: that peer's player, or the local one offline.
func _avatar_figure(peer_id: int) -> Object:
	var who: FcPlayer = null
	if bridge != null and peer_id != 0:
		who = game.player_for(bridge.session_for_peer(peer_id))
	if who == null and player != null and (net == null or peer_id == net.local_peer_id):
		who = player
	return FcMatchText.podium_figure(winner_reveal, _podium_ids, who) if who != null else null


func _exit_tree() -> void:
	# A static outlives this game: the next one a shell loads must not look for its art
	# under this game's mount.
	AwModelCache.set_asset_root("res://")
	FcWeaponSkins.clear()


## The map's own sun, sky and air, replacing whatever the last map had.
##
## [b]Per map, and replaced with the level[/b], because a built-in map carries its lighting
## as a gs-lighting document (`FcMap.lighting`) and the next map may be lit differently.
## Two `WorldEnvironment`s in one tree is the second one ignored with a warning, so the old
## one goes first, with `free()` for the same reason the level does.
func _light() -> void:
	if _lighting != null and is_instance_valid(_lighting):
		remove_child(_lighting)
		_lighting.free()

	_lighting = FcMapLighting.build(game.map)
	add_child(_lighting)


## The movement sampler, with gs-player-controller's default actions registered for any
## the key table has not made yet.
##
## [b]No noclip key.[/b] The addon's default for it is V, which is push to talk here, and
## Fatal Contact's noclip is an administrator's modifier (`noclip` at the console or in chat; the
## motor ignores the bit unless the server granted it). The role is taken off before the
## defaults are registered, so `gs_fps_noclip` is never created on V and V does one thing.
static func make_sampler() -> GSFpsSampler:
	var tunables := FcPlayer.fc_tunables()
	var sampler: GSFpsSampler = GSFpsTouchSampler.new(tunables) if GSPlatform.has_touch() else GSFpsSampler.new(tunables)
	sampler.actions["noclip"] = &""
	var _registered := GSFpsSampler.register_default_actions(sampler)
	return sampler


## Whether C is Duck's second key now ([method FcBindings.slide_takes_c]).
func _slide_on_c() -> bool:
	if presentation == null or presentation.settings == null or presentation.bindings == null:
		return true
	return FcBindings.slide_takes_c(presentation.bindings, presentation.settings)


## A fresh map by id: the game's own, else a subscribed pack's from the catalogue the menu
## lists (so only a solo, accepted, valid one). Null value with ok is not returned: an unknown
## id is a failure here, as the menu's own refusal.
func _build_map(id: StringName) -> GSResult:
	var own: FcMap = FcMap.by_id(id)
	if own != null:
		return GSResult.success(own)
	var def := _catalogue().get_map(id)
	if FcMaps.is_workshop(def):
		return FcMaps.build_workshop(def)
	return GSResult.fail(GSError.CODE_INVALID, "There is no map called '%s'." % id)


# --- Offline ---------------------------------------------------------------
# --- The map menu (M) ------------------------------------------------------

# --- The loadout menu (B) -----------------------------------------------------


## Built once: making the catalogue builds every map, the imported ones included.
var _menu_catalogue: GSMapCatalogue = null
var _catalogue_building := false
const CATALOGUE_SLICE_MS := 8


## The menu's catalogue. Solo, the suggested packs this machine has no link for are listed too
## (fetched when picked, [method _fetch_picked]), as a server lists the ones it names.
func _catalogue() -> GSMapCatalogue:
	if _menu_catalogue == null:
		_adopt_catalogue(FcMaps.catalogue())
	return _menu_catalogue


func _adopt_catalogue(built: GSMapCatalogue) -> void:
	_menu_catalogue = built
	if _offline or _sim_host != null:
		var _adopted := FcMaps.adopt_delivered(_menu_catalogue, FcMaps.standalone_keys(_menu_catalogue))
		if FcMapPredownload.wanted(self):
			FcMapPredownload.run.call_deferred(self)  # perf-lint: allow dynamic_call once per delivered catalogue


## Set by a suite to fetch every map's pack whatever the `predownload_maps` setting says; see [FcMapPredownload].
var predownload_override := false
var _predownloading := false


## Solo: a converted map folder or `.zip` dragged onto the window (`GSMapLocalMaps.watch_drops`) is copied into
## `user://maps` and offered in M as "<title> (local)"; a `<map>_orig` pack draws with its own textures. Never on a
## client of a public server: a local map exists on this machine alone.
## Every drop is answered on screen, on the menu's layer so an open Esc menu does not hide it: "Importing <map>…" while it
## copies, then what was added or why not. A server client, or a build whose gs-map is older than API 24, says so.
func watch_map_drops() -> void:
	if presentation != null and presentation.settings != null \
			and not presentation.settings.changed.is_connected(_on_source_game_path):
		presentation.settings.changed.connect(_on_source_game_path)
	if presentation != null and presentation.settings != null \
			and not presentation.settings.changed.is_connected(_on_predownload_setting):
		presentation.settings.changed.connect(_on_predownload_setting)
	if not is_inside_tree() or get_window().files_dropped.is_connected(_on_files_dropped):
		return
	get_window().files_dropped.connect(_on_files_dropped)
	# Solo: the menu's "Import a map" row opens gs-map's picker; a joined session takes no local map.
	if FcMaps.list_local and game_menu != null and install_drop_intake() != null:
		var _row := GSMapImport.add_menu_row(game_menu, map_import)
	# A map dropped on the executable, or named by --map-path: imported like a window drop, then played.
	_take_cmdline_drops.call_deferred(FcDropPaths.cmdline_args())


## What the refusal says this game takes.
const DROP_TAKES := "a converted map folder (or a download holding one), its .zip, or its .json beside its .bin"
## Fatal Contact's own options whose next argument is their value (never read as a dropped path).
const DROP_VALUE_FLAGS := ["--map", "--mode", "--bots", "--port", "--cvar", "--ready", "--config", "--source-game"]

## gs-map's [GSMapImport] (its drop intake and the menu's picker) every drop goes through, made on first use. The window is
## watched by [method _on_files_dropped] ("Importing…" first), not by the intake.
var map_import: GSMapImport = null
var map_drop: Node = null


func install_drop_intake() -> Node:
	if map_drop == null:
		map_import = GSMapImport.install(self, false)
		map_import.show_status = false
		map_drop = map_import.intake
		map_import.intake.watch_window = false
		map_import.intake.unwatch()
		map_import.intake.value_flags.append_array(PackedStringArray(DROP_VALUE_FLAGS))
		# gs-core reads `--arena-<key> <value>`; `--arena-no-<thing>` is a switch (FcWeaponRoles.OFF_ARG), so no value follows it.
		map_import.intake.config_prefixes = PackedStringArray(["--arena-"])
		map_import.intake.option_takes_value = func(_prefix: String, stem: String) -> bool: return not stem.begins_with("no-")
		map_import.intake.add_acceptor(DROP_TAKES, _claim_drop)
		map_import.imported.connect(_on_map_picked)
	return map_drop


## A map chosen with the menu's picker: the same after-import steps (copy report, source-install fill, host listing) as a drop.
func _on_map_picked(picked: Variant) -> void:
	if str((picked as Dictionary).get("source", "")) != "picker":
		return
	var shown := PackedStringArray()
	for f: String in (picked as Dictionary).get("paths", PackedStringArray()):
		shown.append(f.replace("\\", "/").rstrip("/").get_file())
	var _said := await _on_import_finished(_load_entries((picked as Dictionary).get("added", [])), (picked as Dictionary).get("errors", PackedStringArray()), ", ".join(shown))


## The paths in [param args] (a drop on the executable, `--map-path=<path>`), imported and said like a window drop; the
## first map added is then played. Returns what was said, empty when the command line names no path or this is a joined session.
func _take_cmdline_drops(args: PackedStringArray) -> String:
	# Offline only: a joined session (FcMaps.list_local off) takes no local map, and says nothing of what the command
	# line holds (the connect address it was started with is not a dropped path).
	if not FcMaps.list_local:
		return ""
	var intake := install_drop_intake()
	if intake == null:
		return ""
	var paths: PackedStringArray = intake.call(&"paths_in", args)
	if paths.is_empty():
		return ""
	var said := await import_dropped(paths, "command line")
	var added: Array = (intake.get(&"last_result") as Dictionary).get("added", [])
	if not added.is_empty() and FcMaps.list_local and is_inside_tree():
		var played: GSResult = await call(&"change_from_menu", StringName(str((added[0] as Dictionary)["id"])))
		if not played.ok:
			said = _drop_say("%s\nCould not start it: %s" % [said, played.error.message])
	return said


## The intake's acceptor: [method accept_drop] for a folder holding a converted map ([member GSMapDropIntake.search_depth]
## folders down, 0 = no limit), a `.zip`, or a `.json`/`.bin`; `{}` for anything else, which the intake refuses out loud.
func _claim_drop(path: String, into: String) -> Dictionary:
	var depth := int(map_drop.get(&"search_depth")) if map_drop != null else 3
	var ext := path.get_extension().to_lower()
	if DirAccess.dir_exists_absolute(path):
		if FcDropPaths.pack_dir_under(GSMapLocalMaps, path.replace("\\", "/").rstrip("/"), depth if depth > 0 else -1) == "":
			return {}
	elif ext != "zip" and ext != "json" and ext != "bin":
		return {}
	return accept_drop(path, into, depth)


## The player's own Source game install a dropped `_orig` pack's missing stock textures are read from, LOCAL ONLY
## (FcSourceInstall): this when set (a suite), else the `source_game_path` setting, else the usual Steam folders.
var source_game_path := ""


func source_install() -> String:
	var configured := source_game_path
	if configured == "" and presentation != null and presentation.settings != null:
		configured = presentation.settings.get_string(FcSourceInstall.SETTING)
	return FcSourceInstall.find_install(configured)


func _on_predownload_setting(key: StringName, value: Variant, _why: StringName) -> void:
	if key == &"predownload_maps" and bool(value) and (_offline or _sim_host != null):
		var _got := await FcMapPredownload.run(self)


## A new `source_game_path` (menu or console) fills every local `_orig` pack from it at once, and says what it found.
func _on_source_game_path(key: StringName, _value: Variant, _why: StringName) -> void:
	if key != FcSourceInstall.SETTING:
		return
	var install := source_install()
	var lines := PackedStringArray()
	for one: Dictionary in FcSourceInstall.fill_all(install):
		lines.append("%s: %d filled from %s, %d still stand-ins.%s" % [one["title"], (one["filled"] as Array).size(),
			install, (one["missing"] as Array).size(), "" if str(one["error"]) == "" else " " + str(one["error"]) + "."])
	var _said := _drop_say("\n".join(lines) if not lines.is_empty() else "Source game install: %s. It fills the next dropped _orig map." % (
		install if not FcSourceInstall.archives(install).is_empty() else "none found" if install == "" else install + " has no *_dir.vpk"))


## The gs-map API level with `accept_dropped` (FcLocalMaps.DROP_LEVEL, which is not reachable from here).
const MAP_DROP_LEVEL := 24
## Seconds a drop's answer stays up.
const DROP_SAY_SEC := 9.0
## What the last drop said on screen, for a suite.
var last_drop_said := ""


func _on_files_dropped(files: PackedStringArray) -> void:
	var _said := await import_dropped(files)


## Imports [param files] dropped onto the window (or the executable: [param source] "command line") and says each step on
## screen. Returns the last line said. Each path goes through [method install_drop_intake] when gs-map has it.
func import_dropped(files: PackedStringArray, source: String = "window") -> String:
	var shown := PackedStringArray()
	for f in files:
		shown.append(f.replace("\\", "/").rstrip("/").get_file())
	var names := ", ".join(shown)
	if not FcMaps.list_local:
		return _drop_say("%s: dropped maps play in solo only. Leave this server, start a solo game and drop it again." % names)
	var level := GSAddonApi.build_level("gs_map")
	if level < MAP_DROP_LEVEL:
		return _drop_say("Cannot import %s: this build's gs-map is API %d, importing a dropped map needs %d. Update the game." % [
			names, level, MAP_DROP_LEVEL])
	var _shown := _drop_say("Importing %s…" % names, 0.0)
	# The copy blocks: let the panel draw first.
	if is_inside_tree():
		await get_tree().process_frame
		await get_tree().process_frame
	var added: Array[Dictionary] = []
	var errors := PackedStringArray()
	var intake := install_drop_intake()
	if intake != null:
		var result: Dictionary = intake.call(&"handle", files, source)
		added.append_array(_load_entries(result.get("added", [])))
		errors.append_array(result.get("errors", PackedStringArray()))
	else:
		for f in files:
			var one := accept_drop(f)
			added.append_array(_load_entries(one.get("added", [])))
			errors.append_array(one.get("errors", PackedStringArray()))
	return await _on_import_finished(added, errors, names)


## The dictionaries in [param v], an untyped result's `added` list, as a typed array.
static func _load_entries(v: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: Variant in v:
		if e is Dictionary:
			out.append(e)
	return out


## What a finished import says on screen, and the steps after it ([param added] entries, [param errors] lines, [param names] the paths).
func _on_import_finished(added: Array[Dictionary], errors: PackedStringArray, names: String) -> String:
	var text := on_maps_dropped({"added": added, "errors": errors})
	for entry: Dictionary in added:
		if str(entry.get("name", "")).to_lower().ends_with(ORIG_MARK) and not entry.has("zip"):
			var _filled := FcSourceInstall.fill(str(entry.get("prefix", "")), source_install())
		var looks := looks_line(entry)
		if looks != "":
			text += "\n" + looks
	if not added.is_empty():
		# Where it went, as the player's OS names it (the game-fatal-contact folder: FcUserDir).
		text += "\nCopied to %s." % ProjectSettings.globalize_path(str((added[0] as Dictionary).get("dir", "user://maps")))
	# Under a sim host M lists the server process's catalogue: it is told, and its answer waited for, before M is offered.
	if host_console != null:
		var unlisted := PackedStringArray()
		for entry: Dictionary in added:
			var told: GSResult = await host_console.ask("host_local %s" % str(entry["id"]))
			if not told.ok:
				unlisted.append("%s (%s)" % [str(entry.get("title", entry["id"])), told.error.message])
		if not unlisted.is_empty():
			text += "\nThe solo server could not list %s." % ", ".join(unlisted)
	if text == "":
		text = "Nothing to import in %s." % names
	return _drop_say(text)


## gs-map's `accept_dropped` for one dropped [param path] into [param into], plus what it does not look for: a pack up to
## [param depth] folders down (a whole download; 0 = no limit), the `<map>_orig` pack with the map's own textures before the
## free one beside it, and a folder named `convert`, copied as `<map>/convert` so another map's `convert` does not replace it.
func accept_drop(path: String, into: String = "user://maps", depth: int = 3) -> Dictionary:
	var local_maps: Object = GSMapLocalMaps  # API 24 by name: a call on the class itself does not parse on older hosts
	path = path.replace("\\", "/").simplify_path().rstrip("/")
	if DirAccess.dir_exists_absolute(path):
		var pack := FcDropPaths.pack_dir_under(local_maps, path, depth if depth > 0 else -1)
		if pack.get_file().to_lower().ends_with(ORIG_MARK):
			path = pack  # copied as user://maps/<map>_orig: drawn with its own textures (GSMapLocalMaps.is_original)
		elif pack != "" and pack.get_file() == "convert":
			var map_name := str(local_maps.call(&"prefix_in", pack)).get_file()
			into = into.path_join(map_name)
			FcDropPaths.forget_bare_convert(local_maps, map_name)
			path = pack
		elif pack != "" and pack != path and pack.get_base_dir() != path:
			path = pack  # deeper than gs-map looks (one level)
	return local_maps.call(&"accept_dropped", PackedStringArray([path]), into)


const ORIG_MARK := FcDropPaths.ORIG_MARK
## Missing texture names a drop's answer lists before "and N more".
const LOOKS_LIST := 16


## How the dropped [param entry] will look, from its pack's json, for a map converted from a game's BSP (its json has a
## `licence`): an `_orig` pack names the original textures that are not in it (the game's own, not inside the BSP) and
## are drawn with free stand-ins; a free pack says it has none of the originals. Empty for any other pack.
static func looks_line(entry: Dictionary) -> String:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(str(entry.get("prefix", "")) + ".json"))
	if not parsed is Dictionary or not (parsed as Dictionary).get("licence") is Dictionary:
		return ""
	var data: Dictionary = parsed
	var title := str(entry.get("title", entry.get("id", "")))
	var props := 0
	for model: Variant in (data["licence"] as Dictionary).get("models", []):
		if model is Dictionary:
			props += int((model as Dictionary).get("count", 0))
	var props_said := " Its %d props are stand-in models (the game's models are not in the BSP)." % props if props > 0 else ""
	var orig: Variant = data.get("original_textures")
	if not str(entry.get("name", "")).to_lower().ends_with(ORIG_MARK) or not orig is Dictionary:
		return "%s uses free stand-in textures: the drop has no %s_orig folder with the map's own.%s" % [
			title, str(entry.get("name", "")), props_said]
	var missing: Array = (orig as Dictionary).get("missing", [])
	var filled: Array = (orig as Dictionary).get("filled", [])
	var install := str((orig as Dictionary).get("install", ""))
	var have := int((orig as Dictionary).get("from_base", 0)) + int((orig as Dictionary).get("from_pak", 0)) + filled.size()
	# What the player's own install filled (FcSourceInstall), and how to point at one when none was found.
	var from_game := " %d filled from your game install (%s): %s." % [filled.size(), install, _listed(filled)] \
		if not filled.is_empty() else ""
	if missing.is_empty():
		return "%s uses all %d of its own textures.%s%s" % [title, have, from_game, props_said]
	var hint := " No TF2 install found: set Source game install path (General > Local maps, or source_game_path in the console)." \
		if install == "" else " Not in the archives at %s." % install if filled.is_empty() else ""
	return "%s: %d of %d original textures missing (not in the BSP), using free stand-ins: %s.%s%s%s" % [
		title, missing.size(), have + missing.size(), _listed(missing), from_game, hint, props_said]


static func _listed(names: Array) -> String:
	var out := PackedStringArray()
	for n: Variant in names.slice(0, LOOKS_LIST):
		out.append(str(n))
	if names.size() > LOOKS_LIST:
		out.append("and %d more" % (names.size() - LOOKS_LIST))
	return ", ".join(out)


## [param text] on the menu's toast plate (drawn over an open menu) and on the HUD's notice line; [param seconds] 0 keeps
## the toast up until the next.
func _drop_say(text: String, seconds: float = DROP_SAY_SEC) -> String:
	last_drop_said = text
	if text == "":
		return text
	if game_menu != null and game_menu.has_method(&"toast"):
		game_menu.call(&"toast", text, seconds)
	if hud != null:
		hud.notice(text)
	return text


## What a drop did, in the M menu and on screen: each added map joins the built catalogue (a rebuild is 156 ms), and a
## path that is not a map is said with its reason. Returns the line shown.
func on_maps_dropped(result: Dictionary) -> String:
	var titles := PackedStringArray()
	for entry: Dictionary in result.get("added", []):
		var id := StringName(str(entry["id"]))
		if _menu_catalogue != null and not FcMaps.add_local(_menu_catalogue, id):
			continue
		titles.append(str(entry.get("title", id)))
	var errors: PackedStringArray = result.get("errors", PackedStringArray())
	var lines := PackedStringArray()
	if titles.size() == 1:
		lines.append("Added %s. Press M and pick %s." % [titles[0], titles[0]])
	elif not titles.is_empty():
		lines.append("Added %s. Press M and pick one." % ", ".join(titles))
	if not errors.is_empty():
		lines.append("Could not import %s" % "; ".join(errors))
	var text := "\n".join(lines)
	for line in errors:
		GSLog.warn(CHANNEL, "a dropped path is not a map", {"why": line})
	return text


## Builds [method _catalogue] a few maps a frame once the cover lifts, so neither M nor a map change pays the 156 ms
## (staging02) in one frame. A [method _catalogue] call meanwhile builds it at once, and this one's result is dropped.
func _prebuild_catalogue() -> void:
	if _menu_catalogue != null or _catalogue_building:
		return
	_catalogue_building = true
	var built := await FcMaps.catalogue_async(GSFrameSlice.new(CATALOGUE_SLICE_MS))
	_catalogue_building = false
	if _menu_catalogue == null:
		_adopt_catalogue(built)


## [method _catalogue] without the one-frame build: awaits [method _prebuild_catalogue], starting it if need be.
func _catalogue_sliced() -> GSMapCatalogue:
	_prebuild_catalogue()
	while _menu_catalogue == null:
		await get_tree().process_frame
	return _menu_catalogue


## A picked map whose pack is not on this machine: fetched through gs-cloud under the load cover
## with its progress, then mounted so [code]FcMap.by_id[/code] builds it. Success when nothing was needed.
func _fetch_picked(id: StringName) -> GSResult:
	var def := _catalogue().get_map(id)
	if not FcMaps.is_delivered(def) or FcMap.by_id(id) != null:
		return GSResult.success(null)
	var cloud := GSRegistry.get_service(GSMapLoader.CLOUD_SERVICE)
	var text := "Downloading %s" % def.label()
	gate.hold(&"map", text)
	gate.set_progress(0.0, text)
	var on_progress := func(p: Dictionary) -> void:
		gate.set_progress(float(p.get("fraction", 0.0)), "%s  %d%%" % [text, int(float(p.get("fraction", 0.0)) * 100.0)])
	if cloud != null and cloud.has_signal(&"progress_changed"):
		cloud.connect(&"progress_changed", on_progress)
	var mounted := await FcMaps.mount_delivered(def, GSMapLoader.new(), _menu_catalogue, true)
	if cloud != null and cloud.has_signal(&"progress_changed"):
		cloud.disconnect(&"progress_changed", on_progress)
	gate.set_progress(-1.0)
	gate.release(&"map")
	if mounted.ok and FcMap.by_id(id) == null:
		return GSResult.fail(GSError.CODE_STATE, "%s was fetched but this game cannot build it." % def.label())
	if not mounted.ok and cloud == null:
		return GSResult.fail(GSError.CODE_STATE, "%s is not on this machine and there is no gs-cloud client to fetch it." % def.label())
	return mounted


## What M lists solo, in the ballot's ids so a server's list reads the same: every map that
## can host the mode being played (`map:<id>`), then every mode the map being played can host
## (`mode:<id>`).
func map_menu_rows() -> Array:
	if game == null:
		return []
	var here := game.map.id if game.map != null else &""
	return FcMaps.menu_rows(_catalogue(), here, game.displayed_mode(), FcModes.all(),
		GSMapSuggested.shown(presentation.settings if presentation != null else null))


## The map an offline client starts on: `-- --map <id>`, else [param fallback] ([member FcConfig.default_map]).
##
## An unknown id is said out loud and the default played, because a person who typed a
## map name and got a different room has nothing else to tell the two apart by.
static func _startup_map(fallback: FcMap = null) -> FcMap:
	if fallback == null:
		fallback = FcMap.by_id(FcModes.DEFAULT_MAP_ID)
	var args := OS.get_cmdline_user_args()
	var index := args.find("--map")

	if index < 0 or index + 1 >= args.size():
		var solo := _solo_start_map()
		var start: FcMap = FcMap.by_id(StringName(solo)) if solo != "" else null
		return start if start != null else fallback

	var map: FcMap = FcMap.by_id(StringName(args[index + 1]))

	if map == null:
		GSLog.warn(CHANNEL, "no such map, playing the default", {
			"asked": args[index + 1],
			"known": FcMap.ids() + FcMap.imported_ids(),
		})
		return fallback

	return map


## The shell's solo start map (the site's "Play map"): [method FcSimHost.solo_start_map].
static func _solo_start_map() -> String:
	return FcSimHost.solo_start_map()


## Solo: the same cfg/ layers as a server (lenient here), so shipped defaults and a yml reach a
## solo game; the noblock rules come from their own layers.
func _load_solo_config() -> void:
	_solo_binder = FcConfig.make_binder(game.config, "user://cfg/arena.json")
	GSLog.result(CHANNEL, "solo config", _solo_binder.load_layers())
	game.config_binder = _solo_binder
	# The engine steps once per tick in solo: the start menu's rate, else the one the game declares.
	var asked := FcMenuChoice.rate_from(FcMenuChoice.chosen())
	game.tick_rate = asked if asked > 0 else game.config.tick_rate
	Engine.physics_ticks_per_second = game.tick_rate
	GSLog.result(CHANNEL, "solo noblock", game.make_noblock())


func _say_ready() -> void:
	if _workbench_remote != null:
		_workbench_remote.ask()
	if bridge != null:
		bridge.send_request(FcEvents.Ask.READY)


## A chat line, on the HUD's notice line.
##
## The HUD is the whole chat window this game has, which is a level of ambition rather
## than an oversight: a scrolling window with an input field is a screen, and a screen
## is [GSScreenStack]'s. [GSChatClient] is holding the history the moment somebody
## writes one.
# --- Chat ------------------------------------------------------------------


## Something other than the cover has the keyboard or the screen.
func _input_busy() -> bool:
	return _workbench_open or _attach_open() or (presentation != null and presentation.swallows_input()) \
		or (game_menu != null and game_menu.any_open())


## Movement stops while anything has the keyboard or the screen: the cover, the chat box,
## the console, or gs-menu's menu ([member platform]'s [code]busy_fn[/code] says which). Only
## when none does is it given back, so the console closing while the chat box is still open
## does not walk the player.
func _suspend_input(blocked: bool) -> void:
	if _sampler != null:
		_sampler.suspended = blocked


## Whether the menu, its help, the console, the workbench or a ballot in pointer mode is up, in which case the mouse is a pointer.
func _menu_open() -> bool:
	return _workbench_open or _attach_open() or game_menu != null and game_menu.any_open() or _pointer_modal_up()


func _attach_open() -> bool:
	return attach_panel != null and attach_panel.is_open()


## A `gs_pointer_modal` node (gs-ui's ballot) that has freed the mouse; a click must not recapture it.
func _pointer_modal_up() -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	# Asked several times a frame; with no ballot in the tree (nearly always) no group array is built.
	if tree == null or not tree.has_group(&"gs_pointer_modal"):
		return false
	for node in tree.get_nodes_in_group(&"gs_pointer_modal"):
		if node.has_method(&"is_pointer_mode") and bool(node.call(&"is_pointer_mode")):
			return true
	return false


## What a player typed, on its way to the server.
##
## [b]Nothing is filtered here.[/b] The server decides what a line may contain and its
## answer is the only one that counts; a client that filtered first would be a second
## filter that drifts from the real one.
func _on_chat_submitted(text: String, channel: StringName) -> void:
	if _offline:
		# Offline there is no server to decide anything, so the line goes straight to the
		# log. Saying nothing at all would read as a chat box that does not work.
		if presentation != null and presentation.chat_window != null:
			presentation.chat_window.add_said(
				_local_display_name(), text, Color(0.62, 0.78, 1.0)
			)
		return

	if link != null and link.has_method("send_chat"):
		link.send_chat(text, channel == &"team")


## The server's emoji and links policy reaches the box with the client's chat; a link is shown, never opened.
func _follow_chat_policy(window: GSChatWindow) -> void:
	# extras is typed Node on purpose (it is loaded by path), so `chat` is read as a plain property.
	if extras != null and "chat" in extras and extras.chat != null:
		window.follow_client(extras.chat)

	window.link_clicked.connect(func(_url: String) -> void: pass)


## What to draw beside an offline player's own line.
func _local_display_name() -> String:
	if player != null and player.display_name != "":
		return player.display_name

	return "You"


## A line somebody said, in the chat box, with the name drawn apart from the text.
func _on_said(speaker: String, text: String, kind: String) -> void:
	# The server's own lines also go on the HUD's centre notice. Only those: every line
	# used to, which put whatever anybody typed in the middle of the screen.
	# The server-behind line is a hint, not an event: chat only, or it printed twice and sat over the killed-by text.
	if kind == "system" and hud != null and not text.begins_with(FcConfig.BEHIND_PREFIX):
		hud.notice(text)

	if presentation == null or presentation.chat_window == null:
		return

	presentation.chat_window.own_name = _local_display_name()
	presentation.chat_window.mention_name = presentation.chat_window.own_name

	# The server has already decided who hears a team line; the colour is only so that a
	# player can see which of their own lines went where.
	var speaker_colour := Color(0.55, 0.85, 0.60) if kind == "team" else Color(0.62, 0.78, 1.0)

	if speaker == "":
		presentation.chat_window.add_text(text, Color(0.80, 0.82, 0.86))
		return

	presentation.chat_window.add_said(speaker, text, speaker_colour)


func _on_map_changing(map: GSMapDef) -> void:
	if hud != null:
		hud.notice("Changing map to %s…" % map.name_or_id())


## Asks the server to do something with a prop.
##
## [b]An intent over the wire, and the aim is the only thing on it.[/b] The server
## already knows where this player is — it simulated them — and a client that could
## name its own origin could grab a prop from across the map. What it cannot know is
## where they were looking between two ticks, so that is the claim, and
## `GSPropTool.may_act_on` is what decides whether it reaches.
func _ask_prop(action: int) -> void:
	last_prop_asked = action
	if _offline or bridge == null or player == null:
		return

	var state := player.controller.state

	bridge.send_request(
		FcEvents.Ask.PROP_TOOL,
		FcEvents.write_prop_act(action, state.yaw, state.pitch)
	)


## The player picked a server.
##
## [b]It does not connect, and that is honest rather than lazy.[/b] Joining means
## tearing down this client's netcode, opening a transport at a new address and going
## through gs-server's signon again — which is a launcher's job, and this game is
## loaded BY one. What this does is note the visit, so the server lands in the
## player's history, and say where to go.
func _on_join_requested(entry: GSBrowserEntry) -> void:
	if browser != null:
		browser.note_connected(entry.key())

	if hud != null:
		hud.notice("Join %s at %s" % [entry.name, entry.join_address()])

	GSLog.info(CHANNEL, "the player picked a server", {
		"name": entry.name, "address": entry.join_address()
	})


func _on_notice(text: String) -> void:
	if hud != null:
		hud.notice(text)


## The map vote's cue and countdown. The ballot itself arrives as chat, which is where
## `announce_fn` sends it; this is what chat cannot carry.
func _on_vote(info: Dictionary) -> void:
	var seconds_left := int(info.get("seconds_left", 0))

	if seconds_left > 0 and hud != null:
		hud.notice(
			"%s in %d…" % ["Runoff" if bool(info.get("runoff", false)) else "Map vote", seconds_left]
		)

	if presentation != null:
		presentation.on_vote_cue(StringName(str(info.get("cue", ""))))


## Builds the killer's arm rig for the kill view a beat after the local player's death, off the view's first frame.
func _prepare_killer_arms(killer_id: int, victim_id: int) -> void:
	if player == null or victim_id != player.player_id or killer_id == 0:
		return
	var screen := get_node_or_null("KillViewScreen")
	if screen == null or not screen.has_method(&"prepare_killer_arms"):
		return
	await get_tree().create_timer(0.25).timeout
	if is_instance_valid(screen):
		screen.call(&"prepare_killer_arms", killer_id)


func _on_kill(info: Dictionary) -> void:
	# The feed is gs-ui's and takes an entry, not a dictionary. Rebuilt here rather
	# than replicated as one, because a `GSKillFeed.Entry` has ten fields and three of
	# them are only meaningful on the server that scored it.
	if hud == null or game == null:
		return

	var entry := GSKillFeed.Entry.new()
	entry.killer_key = str(int(info["killer_id"])) if int(info["killer_id"]) != 0 else ""
	entry.victim_key = str(int(info["victim_id"]))
	entry.cause = StringName(String(info["weapon"]))
	entry.headshot = bool(info["headshot"])
	if killcam != null:
		killcam.note_kill(int(info["killer_id"]), int(info["victim_id"]), String(info["weapon"]), entry.headshot)
	_prepare_killer_arms(int(info["killer_id"]), int(info["victim_id"]))

	var killer := game.player_for(int(info["killer_id"]))
	var victim := game.player_for(int(info["victim_id"]))
	entry.killer_name = killer.display_name if killer != null else "the world"
	entry.victim_name = victim.display_name if victim != null else "?"

	hud.show_kill(entry)
	hud.note_kill(info, player.player_id if player != null else 0, entry.killer_name)

	# No floating "HEADSHOT!" tag over the body: the medal row's "Headshot!" (the server's award) is the one
	# headshot call-out, and the two together read as a duplicate (owner footage).
	_draw_body_fall(victim, killer, int(info["killer_id"]), int(info["victim_id"]),
		bool(info.get("critical", false)), GSPlayerDeath.from_dict(info))


## The body of a kill, drawn the same in a solo game and from the KILL message: it comes apart if the
## server's rules say this death breaks one (seeded from the two ids, so every client breaks it the same
## way, pushed away from the killer), then what is left of it falls the way [param death] says.
func _draw_body_fall(
	victim: FcPlayer, killer: FcPlayer, killer_id: int, victim_id: int, critical: bool, death: GSPlayerDeath
) -> void:
	if victim == null:
		return
	var away := Vector3.ZERO
	if killer != null:
		away = victim.global_position - killer.global_position
		away.y = 0.0
	# Not the tick: each client receives this at its own tick, and a seed that differs per client breaks a
	# different arm on every screen.
	var own := victim == player
	if own:
		_stop_death_eyes()
		if death.headshot and presentation != null and presentation.audio != null:
			var _rang := presentation.audio.play(&"helmet_headshot")
	var eyes: bool = own and game.hurt_rules != null and game.hurt_rules.death_eyes and player.camera != null
	if eyes:
		# Its own view shrinks bones out of sight: read the head from the whole body.
		victim._show_whole_body()
	# The crest is a mesh of its own, which the falling body would copy and wear in front of the eye: left off this one.
	var crest: Node3D = victim._crest if eyes and is_instance_valid(victim._crest) and victim._crest.visible else null
	if crest != null:
		crest.visible = false
	var head := FcDeathEyes.head_at(victim.body_mesh) if eyes else Vector3.INF
	var broke := victim.break_body(game.break_rules(), away, victim_id * 7919 + killer_id, critical, death.parts)
	if death.direction == Vector3.ZERO and away != Vector3.ZERO:
		# An older server sent no direction: away from the killer is the honest guess.
		death.direction = away.normalized()
	var fell := victim.fall_body(ragdolls, death, not game.drops_weapon_on_death())
	_note_own_death(victim)
	if crest != null:
		crest.visible = true
	if eyes:
		var look := FcDeathEyes.new()
		if look.start(player.camera, head, broke, fell, FcSpectate._death_cam_length(), death.headshot):
			_death_eyes = look


## A kill in a solo game: the same fall a connected client draws from the KILL message, from
## the death [method FcGame.decide_death] put on the entry.
func _on_solo_kill(entry: GSKillFeed.Entry) -> void:
	if game == null or not String(entry.victim_key).is_valid_int():
		return
	if killcam != null and String(entry.killer_key).is_valid_int():
		killcam.note_kill(int(entry.killer_key), int(entry.victim_key), String(entry.cause), entry.headshot)
	if String(entry.killer_key).is_valid_int():
		_prepare_killer_arms(int(entry.killer_key), int(entry.victim_key))
	if solo_killview != null and String(entry.killer_key).is_valid_int():
		var named := game.player_for(int(entry.killer_key))
		var noted := solo_killview.note_kill(int(entry.killer_key), int(entry.victim_key), {
			"killer": named.display_name if named != null else "", "weapon": String(entry.cause)})
		if not noted.ok:
			GSLog.trace(CHANNEL, "no kill view", {"why": noted.error.message})
	var victim := game.player_for(int(entry.victim_key))
	var death: GSPlayerDeath = entry.get_meta(&"death") if entry.has_meta(&"death") else null
	var killer_id := int(entry.killer_key) if String(entry.killer_key).is_valid_int() else 0
	_draw_body_fall(victim, game.player_for(killer_id), killer_id, int(entry.victim_key),
		bool(entry.get_meta(&"critical", false)), death if death != null else GSPlayerDeath.new())
