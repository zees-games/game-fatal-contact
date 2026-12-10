extends GSGameCheckSuite

const FcMap := preload("../maps/fc_map.gd")
const FcMaps := preload("../game/fc_maps.gd")
const FcModes := preload("../game/fc_modes.gd")

## Every published map pack the solo picker lists, fetched from a real content origin the way a
## native player's first launch meets it: the game's own content client ([GSGameStandaloneContent]),
## [method FcMaps.mount_delivered] with the latest.json fallback, then the map built from the mount.
##
## [codeblock]
## XDG_DATA_HOME=<scratch> godot --headless --path . res://examples/headless_cdn_maps.tscn -- \
##     --content-url https://x-tmc-storez/content --trust-key tmc-dev=$HOME/.config/dot/pack-dev.pub [--filter cp-] [--require-published]
## [/codeblock]
##
## [b]Why it exists[/b] (Nightly fc-native-maps-not-loading): `headless_delivered` publishes its own
## pack and fetches it, so it stayed green while 187 of the 205 listed packs were on no CDN after the
## dev storez moved node. A pack that fails is asked for again over plain HTTP, so the run tells a pack the origin
## does not have (its pinned manifest and latest.json both answer 404: a publish job, counted and listed)
## from one it has but the game cannot load (a check failure: the CDN path, signature, mount or build broke).
## `--require-published` makes the missing ones fail too.
##
## Opt-in, not in game.sh SUITES: it needs the network and a published origin. Use a scratch
## XDG_DATA_HOME, or packs already in `user://gs_cloud` are mounted without a fetch.

const SECTIONS := 2
## Map id prefix -> the mode such a map is converted for, which it must be able to host once mounted.
const PREFIX_MODES := {"cp": &"cp", "ctf": &"ctf"}

var _entered := 0
var _completed := 0
var _base := ""


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	var url := _arg("--content-url")

	if url != "":
		GSGameStandaloneContent.urls_override = PackedStringArray([url])

	var cloud := GSGameStandaloneContent.install(self)

	if not _check(cloud != null, "the game's content client is installed"):
		_finish()
		return

	var config := _trusting_config(_arg("--trust-key"))

	if config != "":
		cloud.set("config_file", config)

	_base = str((GSGameStandaloneContent.settings()["urls"] as PackedStringArray)[0]).trim_suffix("/")
	_line("origin %s" % _base)
	await get_tree().process_frame

	if await _test_origin():
		await _test_every_pack()

	_finish()


## The origin answers HTTP at all: a run that cannot reach it is a failure, never "every map is unpublished".
func _test_origin() -> bool:
	_section("the content origin answers")
	var first := FcMaps.delivered_def(FcMaps.STANDALONE_KEYS[0]) if not FcMaps.STANDALONE_KEYS.is_empty() else null
	var ok := _check(first != null, "the published packs list names packs", "%d keys" % FcMaps.STANDALONE_KEYS.size())

	if ok:
		var status := await _status("%s/%s/latest.json" % [_base, String(first.content_id)])
		ok = _check(status != 0, "%s answers HTTP" % _base, "no answer (offline, TLS or DNS)")

	_done()
	return ok


func _test_every_pack() -> void:
	_section("every listed pack fetches, mounts and builds")
	var filter := _arg("--filter")
	var require := OS.get_cmdline_user_args().has("--require-published")
	var loaded := 0
	var missing := PackedStringArray()

	for key in FcMaps.STANDALONE_KEYS:
		if filter != "" and not key.contains(filter):
			continue

		var def := FcMaps.delivered_def(key)
		var res: GSResult = await FcMaps.mount_delivered(def, GSMapLoader.new(), null, true)

		if not res.ok:
			var why := res.error.message if res.error != null else "?"
			var id := String(def.content_id)
			var pinned := await _status("%s/%s/%s/manifest.json" % [_base, id, def.effective_content_version()])
			var latest := await _status("%s/%s/latest.json" % [_base, id])

			if pinned == 404 and latest == 404:
				missing.append(key)

				if require:
					_check(false, "%s is published" % key, "manifest and latest.json are 404")
			else:
				_check(false, "%s fetches and mounts" % key, "%s (manifest %d, latest.json %d)" % [why, pinned, latest])

			continue

		loaded += 1
		_check_built(key, def)

	_line("%d loaded, %d not on %s%s" % [loaded, missing.size(), _base, "" if missing.is_empty() else ": " + ", ".join(missing)])
	_check(loaded > 0, "at least one listed pack loads from the origin")
	_done()


## The mounted map builds with spawns and meshes, and a converted cp/ctf map hosts its mode or declines it by its manifest.
func _check_built(key: String, def: GSMapDef) -> void:
	var map: FcMap = FcMap.by_id(def.id)
	var spawns := map.spawns.size() if map != null else -1
	var meshes := 0

	if map != null:
		var scene := map.to_scene()
		add_child(scene)
		meshes = scene.find_children("*", "MeshInstance3D", true, false).size()
		scene.queue_free()

	_check(map != null and spawns > 0 and meshes > 0, "%s builds" % key, "spawns %d, meshes %d" % [spawns, meshes])
	var prefix := String(def.id).get_slice("-", 0).get_slice("_", 0)

	if PREFIX_MODES.has(prefix):
		var mode := FcModes.by_id(PREFIX_MODES[prefix])
		var listed: Array = def.meta.get("modes", [])
		var unplayable: Dictionary = def.meta.get("unplayable", {})
		var hosts := FcMaps.supports_mode(def, mode)
		# The prefix is only the converter's hint: a map the audit refuses on purpose (cp-balloon-race: its
		# balloons sit behind logic switches) or whose author put flags, not points, in it (cp-towerbridge, ctf
		# only) is declared as such, is never offered for the mode (supports_mode false) and still hosts free-for-all.
		var declined: bool = not listed.has(String(mode.id)) or unplayable.has(String(mode.id))
		var ffa := FcModes.by_id(&"ffa")
		var ok: bool = hosts or (declined and not hosts and not listed.is_empty() and FcMaps.supports_mode(def, ffa))
		_check(ok, "%s hosts %s, or declines it by its manifest and is not offered for it" % [key, prefix], "modes %s, unplayable %s" % [str(listed), str(unplayable.keys())])


## The HTTP status of a GET of [param url], 0 when nothing answered.
func _status(url: String) -> int:
	var http := HTTPRequest.new()
	add_child(http)

	if http.request(url) != OK:
		http.queue_free()
		return 0

	var reply: Array = await http.request_completed
	http.queue_free()
	return int(reply[1]) if int(reply[0]) == HTTPRequest.RESULT_SUCCESS else 0


## `--trust-key <id>=<public key file>`: a copy of the content config that also trusts that key (a dev
## origin signs with `tmc-dev`, which the shipped config does not trust). "" when not asked for.
func _trusting_config(spec: String) -> String:
	if spec == "":
		return ""

	var key_file := spec.get_slice("=", 1)
	var pem := FileAccess.get_file_as_string(key_file).strip_edges()

	if not _check(spec.contains("=") and pem != "", "--trust-key names a readable key file", spec):
		return ""

	var from := str(GSGameStandaloneContent.settings()["config_file"])
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(from)) if from != "" else null
	var config: Dictionary = parsed if parsed is Dictionary else {}
	var keys: Dictionary = config.get("trusted_keys", {}) if config.get("trusted_keys") is Dictionary else {}
	keys[spec.get_slice("=", 0)] = pem
	config["trusted_keys"] = keys
	var out := "user://fc_cdn_maps_content_%d.json" % OS.get_process_id()
	var file := FileAccess.open(out, FileAccess.WRITE)

	if not _check(file != null, "the trusting content config is written", "%s: %s (is user:// writable?)" % [out, error_string(FileAccess.get_open_error())]):
		return ""

	file.store_string(JSON.stringify(config))
	file.close()
	return out


func _arg(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var at := args.find(name)
	return args[at + 1] if at >= 0 and at + 1 < args.size() else ""


func _finish() -> void:
	_report_sections(_entered, _completed, SECTIONS)


func _section(title: String) -> void:
	_entered += 1
	_line("")
	_line("-- %s" % title)


func _done() -> void:
	_completed += 1


func _line(text: String) -> void:
	print(text)
