extends Node

## Every converted deathmatch map (fc-dm-maps, linked at maps/imported_dm) against every mode it lists: the map x mode
## matrix (playable yes/no with the reason, `FcMapModeAudit.unplayable`) and the per-map trigger audit (hurt volumes,
## spawn rooms the game drops, killing volumes over objectives, switched-off teleports, ladders, water), printed. Then:
## the catalogue's `supports_mode` refuses exactly the refused modes, so the M menu and the vote never offer them;
## cp-balloon-race's balloons (reached by teleports that capture logic switches on, which is not run) refuse Control
## Point, while teleports aimed at spawns (`not_run.spawn_staging`) are no route and team-filtered hurts
## (`mechanics.hurt_team`) block no objective for both sides (`_synthetic`); every offered CP map has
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

	_synthetic()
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
	print("  %-28s %s | hurt %d (damaging %d, spawn rooms %d, live killing %d, objectives in killing %d) teleports off %d staging %d team hurts %d ladders %d water %d" % [
		id, " ".join(row) if not row.is_empty() else "(no list)", audit.hurts, audit.damaging, audit.spawn_rooms,
		audit.live_killing, audit.objectives_in_killing, audit.switched_off_teleports, audit.spawn_staging, audit.team_hurts, audit.ladders, audit.water])
	_check(int(audit.objectives_in_killing) == 0 or not unplayable.is_empty(), "%s no offered objective inside a killing volume" % id)

	if id == "cp-balloon-race":
		_check(unplayable.has("cp"), "cp-balloon-race refuses Control Point", str(unplayable.get("cp", "offered")))
		_check(str(unplayable.get("cp", "")).contains("teleport") and str(unplayable.get("cp", "")).contains("capture logic"),
			"cp-balloon-race's reason names the capture-logic teleports")
	return unplayable.size()


## The audit's rules on small hand-made manifests, so they hold without the converted maps linked.
func _synthetic() -> void:
	var spawn := {"origin": [0, 0, 0]}
	var high := {"name": "A", "origin": [0, 3000, 0]}
	var low := {"name": "B", "origin": [100, 0, 0]}
	var off := {"class": "trigger_teleport", "name": "t", "by": ["logic_relay"], "min": [0, 0, 0], "max": [1, 1, 1], "team": "red", "target": "balloon_tele01"}
	var base := {"modes": ["cp"], "spawns": [spawn], "control_points": [high, low]}

	var gated := base.duplicate(true)
	gated["not_run"] = {"switched_off": [off]}
	_check(FcMapModeAudit.unplayable(gated).has("cp"), "a high point behind a team teleport that logic switches on is refused")

	# The same teleport aimed at a spawn is staging, however the manifest files it.
	var staged := base.duplicate(true)
	var pad := off.duplicate()
	pad["target"] = "spawn_allies_shore_16"
	staged["not_run"] = {"switched_off": [pad]}
	_check(FcMapModeAudit.switched_off_teleports(staged) == 0 and FcMapModeAudit.unplayable(staged).is_empty(),
		"a teleport aimed at a spawn is not a travel route")
	var filed := base.duplicate(true)
	filed["not_run"] = {"spawn_staging": [pad, pad], "switched_off": []}
	_check(FcMapModeAudit.spawn_staging(filed) == 2 and FcMapModeAudit.unplayable(filed).is_empty(),
		"not_run.spawn_staging is counted and is no route")

	# A kill field for one side over a point leaves it to the other: it is not a killing volume.
	var team := base.duplicate(true)
	team["mechanics"] = {"hurt_team": [{"min": [-50, 2900, -50], "max": [50, 3100, 50], "damage": 9999999.0, "team": "red"}]}
	var audit := FcMapModeAudit.trigger_audit(team)
	_check(int(audit.team_hurts) == 1 and int(audit.live_killing) == 0 and not FcMapModeAudit.unplayable(team).has("cp"),
		"a team-filtered kill field blocks no objective for both sides")
