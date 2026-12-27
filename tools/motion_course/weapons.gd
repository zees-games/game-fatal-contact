extends RefCounted
## The motion course's weapons script, in course.gd's shape (VERSION, segments(), length(), command()): every catalogue
## weapon draws, idles, aims, fires, reloads (tactical and empty), switches away and back, and melees, standing still.
## "melee" is the quick melee (the bash key), so only weapons that have one get it; the knife's attack is its "fire".
## Segments are named "<weapon>/<action>" and also carry "weapon", "action" and "refill": the driver gives that weapon
## full ammo at a segment's first tick, and draws it (a real switch, not an instant equip) when command() names it.
## "-- --weapons=rifle,knife" plans only those; a segment's content does not depend on which others are planned.
## Bump VERSION on any change to what a bot does; a run is compared only with a run of the same VERSION.

const ClipRules := preload("../fc_clip_rules.gd")
const Judge := preload("../anim_review_judge.gd")

const VERSION := 3
const TICK_RATE := 60
const ACTIONS: Array[String] = ["draw", "idle", "aim", "fire", "reload_tactical", "reload_empty", "switch", "melee"]
## fc_clip_rules.skip_reason's name for an action, where it differs.
const RULE_NAMES := {"aim": "ads"}
## anim_review_judge.gd's clip key for an action, where it differs: its "ads" and "draw" rules apply.
const JUDGE_KEYS := {"aim": "ads", "switch": "draw"}
## Ticks before a segment's first input, and the still tail after its last.
const LEAD := 30
const TAIL := 60
## A button tap.
const TAP := 4
## Filmed last: what they leave in the air (a flash, fire, smoke) would fog the next weapon's clips.
const LINGERING: Array[String] = ["flash", "incendiary", "smoke"]

static var _segments: Array[Dictionary] = []
static var _starts := PackedInt64Array()
## Per segment: [[from, to, action]] held buttons and [[from, weapon]] in hand, ticks from the segment's start.
static var _holds: Array[Array] = []
static var _hands: Array[Array] = []


static func segments() -> Array[Dictionary]:
	_build()
	return _segments


static func length() -> int:
	_build()
	if _segments.is_empty():
		return 0
	var last: Dictionary = _segments[-1]
	return int(last["start"]) + int(last["ticks"])


## Why [param action] is not filmed for this weapon, or "". The bash key does nothing on a weapon without a bash.
static func skip_reason(action: String, id: StringName, def: GSWeaponDef) -> String:
	if action == "melee" and not AwWeaponBash.can_bash(def):
		return "no quick melee"
	return ClipRules.skip_reason(str(RULE_NAMES.get(action, action)), id, def)


static func command(_bot: int, tick: int) -> Dictionary:
	_build()
	var actions := PackedStringArray()
	var weapon := &""
	var i := _starts.bsearch(tick, false) - 1
	if i >= 0 and tick < length():
		var t: int = tick - _starts[i]
		for hand: Array in _hands[i]:
			if t >= int(hand[0]):
				weapon = hand[1]
		for hold: Array in _holds[i]:
			if t >= int(hold[0]) and t < int(hold[1]) and not actions.has(str(hold[2])):
				actions.append(str(hold[2]))
	return {"move": Vector2.ZERO, "yaw": 0.0, "pitch": 0.0, "actions": actions, "weapon": weapon}


## Judges a run's weapon frames in place with the animation review's rules (docs/anim-review.md). [param run] is
## {"fps": int, "clips": {segment: {"frames": [anim_review.gd sample dictionaries]}}}; each clip gains "verdict"
## {"worst", "counts", "fail"} and the run "course_version" and "planned", which weapon_report.py reads.
## [param model_facts] is anim_review.gd's ModelChecks.model_facts per weapon_id, when the sampler has it.
static func judge_run(run: Dictionary, model_facts := {}) -> Dictionary:
	var planned: Array[String] = []
	for s: Dictionary in segments():
		planned.append(str(s["name"]))
	run["course_version"] = VERSION
	run["planned"] = planned
	var clips: Dictionary = run["clips"]
	for name: String in clips:
		var clip: Dictionary = clips[name]
		var action := name.get_slice("/", 1)
		var frames: Array[Dictionary] = []
		frames.assign(clip["frames"])
		clip["weapon"] = name.get_slice("/", 0)
		clip["action"] = action
		var judge := Judge.new(int(run.get("fps", TICK_RATE)), "fp_" + str(JUDGE_KEYS.get(action, action)), model_facts)
		clip["verdict"] = judge.judge(frames)
	return run


static func _build() -> void:
	if not _segments.is_empty():
		return
	preload("../../game/fc_weapon_roles.gd").ensure()
	var only := PackedStringArray()
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--weapons="):
			only = arg.trim_prefix("--weapons=").split(",", false)
	var table := AwWeaponCatalogue.table()
	var start := 0
	var ids := ClipRules.weapon_ids()
	for id: String in LINGERING:
		if ids.has(id):
			ids.erase(id)
			ids.append(id)
	for id: String in ids:
		if not only.is_empty() and not only.has(id):
			continue
		var def: GSWeaponDef = table[StringName(id)]
		var partner := &"knife"
		if def.slot == (table[partner] as GSWeaponDef).slot:
			partner = &"pistol"
		for action: String in ACTIONS:
			if skip_reason(action, StringName(id), def) != "":
				continue
			var holds: Array = []
			var hands: Array = [[0, StringName(id)]]
			var ticks := _plan(action, def, table[partner], holds, hands)
			_segments.append({"name": "%s/%s" % [id, action], "start": start, "ticks": ticks,
					"weapon": id, "action": action, "refill": true})
			_starts.append(start)
			_holds.append(holds)
			_hands.append(hands)
			start += ticks


## Fills [param holds] and [param hands] for one segment and returns its length in ticks.
static func _plan(action: String, def: GSWeaponDef, partner: GSWeaponDef, holds: Array, hands: Array) -> int:
	var deploy := _course_ticks(def, def.deploy_ticks)
	match action:
		"draw":
			hands.clear()
			hands.append([0, partner.id])
			hands.append([TICK_RATE, def.id])
			return TICK_RATE + deploy + TAIL
		"idle":
			return TICK_RATE * 2
		"aim":
			holds.append([LEAD, LEAD + 120, "aim"])
			var shot_end := _shots(def, LEAD + 60, 1, holds)
			holds[0][1] = maxi(int(holds[0][1]), shot_end + LEAD)
			return int(holds[0][1]) + TAIL
		"fire":
			if def.fire_mode == GSWeaponDef.Fire.AUTO:
				holds.append([LEAD, LEAD + 90, "fire"])
				return LEAD + 90 + TAIL
			return _shots(def, LEAD, 3, holds) + TAIL
		"reload_tactical":
			var at := _shots(def, LEAD, 1, holds) + LEAD
			holds.append([at, at + TAP, "reload"])
			return at + _reload_ticks(def) + TAIL
		"reload_empty":
			var rounds := ceili(float(def.magazine) / float(maxi(def.cost_per_use, 1)))
			var end := LEAD
			if def.fire_mode == GSWeaponDef.Fire.AUTO:
				end += (rounds + 2) * maxi(1, _course_ticks(def, def.use_interval_ticks))
				holds.append([LEAD, end, "fire"])
			else:
				var per_press := maxi(def.burst_count, 1) if def.fire_mode == GSWeaponDef.Fire.BURST else 1
				end = _shots(def, LEAD, ceili(float(rounds) / per_press), holds)
			# A weapon with auto_reload has started by now; the tap starts the others.
			holds.append([end + TAP, end + TAP * 2, "reload"])
			return end + TAP * 2 + _reload_ticks(def) + TAIL
		"switch":
			var back := LEAD + _course_ticks(def, def.holster_ticks) + _course_ticks(partner, partner.deploy_ticks) + LEAD
			hands.append([LEAD, partner.id])
			hands.append([back, def.id])
			return back + _course_ticks(partner, partner.holster_ticks) + deploy + TAIL
		"melee":
			holds.append([LEAD, LEAD + TAP, "melee"])
			holds.append([LEAD + 90, LEAD + 90 + TAP, "melee"])
			return LEAD + 180
	return TICK_RATE


## [param count] separate trigger presses from tick [param at]; returns the tick the last one's cadence ends.
static func _shots(def: GSWeaponDef, at: int, count: int, holds: Array) -> int:
	var press := TAP
	if def.fire_mode == GSWeaponDef.Fire.CHARGE or def.fire_mode == GSWeaponDef.Fire.HOLD:
		press = _course_ticks(def, def.charge_ticks) + TAP
	var cadence := _course_ticks(def, def.use_interval_ticks)
	if def.fire_mode == GSWeaponDef.Fire.BURST:
		cadence += _course_ticks(def, def.burst_interval_ticks) * maxi(def.burst_count - 1, 0)
	var period := maxi(press + TAP, cadence + TAP)
	for i in count:
		holds.append([at + i * period, at + i * period + press, "fire"])
	return at + count * period


static func _reload_ticks(def: GSWeaponDef) -> int:
	if def.reload_per_round:
		return _course_ticks(def, def.reload_start_ticks + def.reload_ticks * def.magazine)
	return _course_ticks(def, def.reload_ticks)


## A definition's tick count at the course's rate.
static func _course_ticks(def: GSWeaponDef, authored: int) -> int:
	var rate := def.authored_tick_rate if def.authored_tick_rate > 0 else AwWeaponCatalogue.TICK_RATE
	return ceili(float(authored) * TICK_RATE / float(rate))
