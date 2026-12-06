extends Node

## Every converted deathmatch map (fc-dm-maps, linked at maps/imported_dm) against every mode it lists: the map x mode
## matrix (playable yes/no with the reason, `FcMapModeAudit.unplayable`) and the per-map trigger audit (hurt volumes,
## spawn rooms the game drops, killing volumes over objectives, switched-off teleports, ladders, water), printed. Then:
## the catalogue's `supports_mode` refuses exactly the refused modes, so the M menu and the vote never offer them;
## cp-balloon-race's balloons (reached by logic-switched teleports) refuse Control Point; every offered CP map has
## two reachable points and every offered CTF map two flag homes. Skips (exit 0, says so) without the link.
## Run: [code]./game.sh test headless_map_modes[/code]

const FcMaps := preload("../game/fc_maps.gd")
const FcModes := preload("../game/fc_modes.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcMapModeAudit := preload("../maps/fc_map_mode_audit.gd")

var _checks := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
	if not condition or detail != "":
		print("  [%s] %s%s" % ["ok" if condition else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _run() -> void:
	var root := "res://maps/imported_dm"
	var dir := DirAccess.open(root)
	if dir == null:
		print("map_modes: no maps/imported_dm link, nothing to check (link fc-dm-maps)")
		get_tree().quit(0)
		return

	var ids := Array(dir.get_directories())
	ids.sort()
	var maps := 0
	var refused := 0
	for id: String in ids:
		var path := "%s/%s/%s.json" % [root, id, id]
		if not FileAccess.file_exists(path):
			continue
		var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not doc is Dictionary:
			_check(false, "%s manifest parses" % id)
			continue
		maps += 1
		refused += _map(id, doc as Dictionary)

	_check(maps > 0, "at least one converted map present", "%d maps" % maps)
	print("map_modes: %d maps, %d refused modes, %d checks, %d failed" % [maps, refused, _checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


## Prints one map's matrix row and trigger audit and checks it; returns how many listed modes it refuses.
func _map(id: String, doc: Dictionary) -> int:
	var listed: Array = doc.get("modes", [])
	var unplayable := FcMapModeAudit.unplayable(doc)

	var def := GSMapDef.new()
	def.id = StringName(id)
	def.meta = {"modes": listed, "unplayable": unplayable, "teams": true, "imported": true}

	var row: PackedStringArray = []
	for mode_id: Variant in listed:
		var mode := FcModes.by_id(StringName(str(mode_id)))
		var why := str(unplayable.get(str(mode_id), ""))
		row.append("%s=%s" % [mode_id, "yes" if why == "" else "NO"])
		if mode == null:
			continue
		_check(FcMaps.supports_mode(def, mode) == (why == ""), "%s %s offered only if playable" % [id, mode_id])
		if why != "":
			print("    %s %s refused: %s" % [id, mode_id, why])
		elif str(mode_id) == "cp":
			_check((doc.get("control_points", []) as Array).size() >= FcMapModeAudit.MIN_CONTROL_POINTS, "%s cp has two points" % id)
		elif str(mode_id) == "ctf":
			var teams := {}
			for flag: Variant in doc.get("flag_spawns", []):
				teams[str((flag as Dictionary).get("team", ""))] = true
			_check(teams.size() >= 2, "%s ctf has two flag homes" % id)

	var audit := FcMapModeAudit.trigger_audit(doc)
	print("  %-28s %s | hurt %d (damaging %d, spawn rooms %d, live killing %d, objectives in killing %d) teleports off %d ladders %d water %d" % [
		id, " ".join(row) if not row.is_empty() else "(no list)", audit.hurts, audit.damaging, audit.spawn_rooms,
		audit.live_killing, audit.objectives_in_killing, audit.switched_off_teleports, audit.ladders, audit.water])
	_check(int(audit.objectives_in_killing) == 0 or not unplayable.is_empty(), "%s no offered objective inside a killing volume" % id)

	if id == "cp-balloon-race":
		_check(unplayable.has("cp"), "cp-balloon-race refuses Control Point", str(unplayable.get("cp", "offered")))
		_check(str(unplayable.get("cp", "")).contains("teleport"), "cp-balloon-race's reason names the switched-off teleports")
	return unplayable.size()
