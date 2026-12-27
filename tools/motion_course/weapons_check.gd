extends Node
## Checks that tools/motion_course/weapons.gd covers every catalogue weapon and action, and that judge_run and
## weapon_report.py work on a sample. Exits 1 on any failure.
##   hv <worktree> scene res://tools/motion_course/weapons_check.tscn

var _passed := 0
var _failed := 0


func _ready() -> void:
	# Loaded here so a parse error fails the run instead of leaving a scene that never quits.
	var weapons: GDScript = load("res://tools/motion_course/weapons.gd")
	if weapons == null or not weapons.can_instantiate():
		print("weapons_check: weapons.gd does not load")
		get_tree().quit(1)
		return
	_check_plan(weapons)
	_check_report(weapons)
	print("weapons_check: %d passed, %d failed" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _ok(good: bool, what: String) -> void:
	if good:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: ", what)


func _check_plan(weapons: GDScript) -> void:
	var segments: Array[Dictionary] = weapons.segments()
	var rules: GDScript = weapons.ClipRules
	var table := AwWeaponCatalogue.table()
	var by_name := {}
	var next := 0
	for s: Dictionary in segments:
		by_name[s["name"]] = s
		_ok(int(s["start"]) == next and int(s["ticks"]) > 0, "%s is not contiguous" % s["name"])
		next = int(s["start"]) + int(s["ticks"])
	_ok(weapons.length() == next and next > 0, "length() is not the last segment's end")
	var expected := 0
	var skipped := {}
	var ids: Array[String] = rules.weapon_ids()
	for id: String in ids:
		for action: String in weapons.ACTIONS:
			var key := "%s/%s" % [id, action]
			var reason: String = weapons.skip_reason(action, StringName(id), table[StringName(id)])
			if reason != "":
				skipped[reason] = int(skipped.get(reason, 0)) + 1
				_ok(not by_name.has(key), "%s is planned but skipped: %s" % [key, reason])
				continue
			expected += 1
			_ok(by_name.has(key), "%s is not planned" % key)
			if by_name.has(key):
				_check_commands(weapons, by_name[key], table[StringName(id)])
	_ok(not by_name.has("knife/melee") and by_name.has("pistol/melee"), "only a weapon with a bash melees")
	_ok(expected == segments.size(), "%d segments planned, %d expected" % [segments.size(), expected])
	_ok(weapons.command(0, weapons.length())["weapon"] == &"", "a command past the end holds a weapon")
	print("weapons_check: course v%d, %d weapons, %d segments, %.1f min, skipped %s" % [
			weapons.VERSION, ids.size(), segments.size(), weapons.length() / 3600.0, skipped])


func _check_commands(weapons: GDScript, s: Dictionary, def: GSWeaponDef) -> void:
	var presses := {}
	var held := {}
	var in_hand: Array[StringName] = []
	var before := PackedStringArray()
	for tick in range(int(s["start"]), int(s["start"]) + int(s["ticks"])):
		var cmd: Dictionary = weapons.command(0, tick)
		var actions: PackedStringArray = cmd["actions"]
		for a: String in actions:
			held[a] = int(held.get(a, 0)) + 1
			if not before.has(a):
				presses[a] = int(presses.get(a, 0)) + 1
		before = actions
		if in_hand.is_empty() or in_hand[-1] != cmd["weapon"]:
			in_hand.append(cmd["weapon"])
	var name: String = s["name"]
	var id := def.id
	_ok(before.is_empty() and in_hand[-1] == id, "%s does not end still and holding the weapon" % name)
	match str(s["action"]):
		"draw":
			_ok(in_hand.size() == 2 and presses.is_empty(), "%s does not switch to the weapon" % name)
		"idle":
			_ok(in_hand.size() == 1 and presses.is_empty(), "%s is not idle" % name)
		"switch":
			_ok(in_hand.size() == 3 and in_hand[0] == id, "%s does not switch away and back" % name)
		"aim":
			_ok(presses.has("aim") and presses.has("fire"), "%s does not aim and fire" % name)
		"fire":
			_ok(presses.has("fire") and not presses.has("reload"), "%s does not fire" % name)
		"reload_tactical":
			_ok(presses.get("fire", 0) == 1 and presses.get("reload", 0) == 1, "%s does not fire once and reload" % name)
		"reload_empty":
			# Enough trigger for the whole magazine: ticks held on an automatic, presses otherwise.
			var rounds := ceili(float(def.magazine) / float(maxi(def.cost_per_use, 1)))
			var enough: bool = presses.get("fire", 0) * maxi(def.burst_count if def.fire_mode == GSWeaponDef.Fire.BURST else 1, 1) >= rounds
			if def.fire_mode == GSWeaponDef.Fire.AUTO:
				var rate := def.authored_tick_rate if def.authored_tick_rate > 0 else AwWeaponCatalogue.TICK_RATE
				enough = int(held.get("fire", 0)) / 60.0 >= rounds * def.use_interval_ticks / float(rate)
			_ok(enough and presses.get("reload", 0) == 1, "%s does not empty the magazine and reload" % name)
		"melee":
			_ok(presses.get("melee", 0) == 2, "%s does not melee twice" % name)


## A sample run: a still clip, one with a hand off the grip, and every other planned clip missing.
func _check_report(weapons: GDScript) -> void:
	var names: Array[String] = [weapons.segments()[0]["name"], weapons.segments()[1]["name"]]
	var dir := OS.get_user_data_dir().path_join("motion_weapons_check")
	DirAccess.make_dir_recursive_absolute(dir)
	var paths: Array[String] = []
	for hand_error: float in [0.0, 0.2]:
		var run := {"fps": 60, "clips": {}}
		for i in names.size():
			var frames: Array = []
			for f in 10:
				frames.append({"hand_error": hand_error if i == 1 else 0.0, "deploy": f / 9.0, "weapon_id": 1,
						"weapon": [0.1, -0.1, -0.4]})
			run["clips"][names[i]] = {"frames": frames}
		weapons.judge_run(run)
		var fails: Array = run["clips"][names[1]]["verdict"]["fail"]
		_ok(fails.is_empty() == (hand_error == 0.0), "judge_run on hand_error %.1f gave %s" % [hand_error, fails])
		paths.append(dir.path_join("run%d.json" % paths.size()))
		var file := FileAccess.open(paths[-1], FileAccess.WRITE)
		file.store_string(JSON.stringify(run))
		file.close()
	var script := ProjectSettings.globalize_path("res://tools/motion_course/weapon_report.py")
	var out: Array = []
	var code := OS.execute("python3", ["-I", script, paths[1], paths[0]], out, true)
	var text := "".join(out)
	_ok(code == 1, "weapon_report.py exit %d" % code)
	for want: String in ["2/%d clips" % weapons.segments().size(), "%s: hand off grip 0.200 m" % names[1],
			"NOT RECORDED", "hand 0.000->0.200 worse", "== 1 clips changed =="]:
		_ok(text.contains(want), "report lacks '%s':\n%s" % [want, text.left(1500)])
