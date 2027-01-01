extends RefCounted
## `sv_rust_tick` (default on): parts of the server tick run in gs-sim's GSSimWorld: flashlights, weapon turns
## (fc_rust_weapons.gd), hitscan damage (fc_rust_shots.gd), objective players (GSSimFcObjectives).
## A player whose script is not FcPlayer keeps the script for all (logged once).

## The GSSimWorld API this is written against.
const API := 3
const FcRustWeapons := preload("fc_rust_weapons.gd")
const CHANNEL := &"rust_tick"

static var enabled := true
## The weapon turns' half of the switch.
var guns := FcRustWeapons.new()

var _world: RefCounted = null
var _on := false
## The roster generation and the switch the native flashlight marking last ran for.
var _lamp_gen := -1
var _lamp_on := false
## Flashlight rows the world has stepped, for a harness to report that it ran.
var stepped := 0
## Why the whole tick stays in script; empty while the world runs.
var _refused := ""
## Players already logged as kept in script.
var _overridden: Dictionary[int, bool] = {}
## Whether this match's blockers ([method blockers]) have been logged.
var _told := false


static func add_cvar(m: GSModule) -> void:
	m.add_cvar("sv_rust_tick", "1" if enabled else "0",
		"1: gs-sim's GSSimWorld runs the parts of the server tick it can (now: flashlights, weapon turns, hitscan shots and their damage); any overridden part stays in script, and movement, projectiles and objectives have their own sv_native_* switches; 0: the script tick",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			enabled = new_value.to_float() >= 0.5)


## The world while it runs the tick's parts, else null; its rows are this tick's once gs-sim's driver began it (`gun_turn.rs`).
func world() -> RefCounted:
	return _world if _on else null


## Once a match: what stays in script, and why.
# hot-script: rules checked once per match or owner: what the script overrides. Per-tick work here: WRITE IT IN RUST.
func tell_blockers(combat: GSCombatManager) -> void:
	_told = true
	var why := blockers(combat)
	for part: String in why:
		GSLog.info(CHANNEL, "sv_rust_tick: %s stay in script: %s" % [part, "; ".join(why[part])])


## The GDScript hooks installed on [param combat] that keep every shot in script, by part; anything else that keeps a
## tick's shots there is counted in fc_rust_shots.gd. Team, shot feet and shot crouch hooks go over as data.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func blockers(combat: GSCombatManager) -> Dictionary[String, PackedStringArray]:
	var shots := PackedStringArray()
	if combat != null:
		for hook: StringName in [&"pass_through_fn", &"limb_target_fn"]:
			if (combat.get(hook) as Callable).is_valid():  # perf-lint: allow dynamic_call once a match
				shots.append("%s is set" % hook)
		if not combat.trace is GSTracePhysics and not (combat.trace is GSTraceFlat and ClassDB.class_has_method(&"GSSimWorld", &"set_flat_walls")):
			shots.append("this map's trace is neither a physics one nor one this gs-sim has flat walls for")
	var out: Dictionary[String, PackedStringArray] = {}
	if not shots.is_empty():
		out["shots and damage"] = shots
	return out


## Makes the world once. False (logged once) without a gs-sim library that has it.
# hot-script: rules checked once per match or owner: what the script overrides. Per-tick work here: WRITE IT IN RUST.
func _open() -> bool:
	if _world != null:
		return true
	if not _refused.is_empty():
		return false
	if not ClassDB.class_exists(&"GSSimWorld"):
		_refused = "this gs-sim library has no GSSimWorld"
	elif ClassDB.class_get_integer_constant(&"GSSimWorld", &"API") < API:
		_refused = "GSSimWorld's API is below %d" % API
	if not _refused.is_empty():
		GSLog.info(CHANNEL, "sv_rust_tick 1, but the whole tick runs in script: %s" % _refused)
		return false
	_world = ClassDB.instantiate(&"GSSimWorld")
	GSLog.info(CHANNEL, "sv_rust_tick: flashlights, weapon turns and hitscan shots run in GSSimWorld; movement, projectiles and objectives use their own native switches (sv_native_*); the match and the game's rules run in script")
	return true
