extends RefCounted

## Where a drawn body's bullets went off its view, rebuilt on this client so its tracer follows the bullet, not the view.

## The most rounds one frame may rebuild (a hitch is not a 4000-round burst).
const MAX_SHOTS := 8
const RULES_HOOKS: PackedStringArray = ["apply", "posture"]
const GUN_HOOKS: PackedStringArray = ["recoil_posture"]

## gs-weapon's `recoil_row` script (API 54), by path.
static var _rows: GDScript = null

var _state := {}
var _id: StringName = &""
## This body's burst in gs-sim (`GSSimShotTrace`); null on a library without it.
var _native: RefCounted = null
var _asked := false
## What the row held in gs-sim was made from, and the tick of the last shot.
var _rules: GSWeaponRecoilRules = null
var _gun: GSWeaponHitscan = null
var _rate := 0
var _last := 0
## The rules or gun a script overrides, and so the script path.
var _plain := false
var _was_native := false


## [param aim] (the body's view direction) turned by the bullet offset of the last of [param fired] rounds of the gun
## [param id] of [param catalogue] this frame, posture from [param state] and, when it holds that gun, [param arsenal]'s own behaviour;
## [param aim] unchanged with recoil patterns off or an unknown gun.
func turned(aim: Vector3, id: StringName, catalogue: GSWeaponCatalogue, arsenal: GSWeaponArsenal, state: GSFpsState,
		fired: int) -> Vector3:
	var rules := GSWeaponRecoilRules.of(arsenal)
	if rules == null or aim == Vector3.ZERO or catalogue == null or id == &"" or not catalogue.has(id):
		return aim
	var def := catalogue.get_def(id)
	var b := def.tuning as GSWeaponBallistics if def != null else null
	if b == null:
		return aim
	var slot: GSWeaponSlot = arsenal.current()
	var behaviour: Object = slot.behaviour if slot != null and slot.behaviour != null and slot.behaviour.def == def else null
	var rate := maxi(Engine.physics_ticks_per_second, 1)
	var now := int(Time.get_ticks_msec() * rate / 1000)
	var native := _held_row(rules, behaviour as GSWeaponHitscan, b, def.id, rate, now)
	if def.id != _id or native != _was_native:
		_id = def.id
		_was_native = native
		_state.clear()
		if _native != null:
			_native.clear()
	if native:
		return _native.turned(aim, now, maxi(def.use_interval_ticks, 1), clampi(fired, 1, MAX_SHOTS),
			state.horizontal_speed() if state != null else 0.0, state != null and not state.is_grounded(),
			state != null and state.is_crouched())
	var ctx := GSWeaponContext.new()
	if state != null:
		ctx.speed = state.horizontal_speed()
		ctx.airborne = not state.is_grounded()
		ctx.crouched = state.is_crouched()
	var weapon := 1.0
	if behaviour != null and behaviour.has_method(&"recoil_posture"):
		weapon = behaviour.call(&"recoil_posture", b, ctx)  # perf-lint: allow dynamic_call hitscan behaviours only, once a shot
	var out := GSWeaponOutcome.new()
	var offset := Vector2.ZERO
	var n := clampi(fired, 1, MAX_SHOTS)
	var interval := maxi(def.use_interval_ticks, 1)
	for i in n:
		ctx.tick = now - (n - 1 - i) * interval
		offset = rules.apply(out, b, _state, ctx, def.id, rate, weapon)
	return GSWeaponRecoilRules.offset_direction(aim, offset)


# Whether gs-sim holds this gun's row: sent when the rules, the gun, the rate or a rules cvar changed, and with the first
# shot after a quarter second without one (a property written without its cvar). A script that overrides a hook, a body
# whose own behaviour does not hold the gun and a library without the class keep the script.
func _held_row(rules: GSWeaponRecoilRules, gun: GSWeaponHitscan, b: GSWeaponBallistics, id: StringName, rate: int,
		now: int) -> bool:
	if gun == null or not _has_native():
		return false
	var quiet := (now - _last) * 4 > rate
	_last = now
	if rules == _rules and gun == _gun and rate == _rate and id == _id and not quiet:
		return _plain
	if rules != _rules:
		if _rules != null and _rules.changed.is_connected(_forget_row):
			_rules.changed.disconnect(_forget_row)
		if not rules.changed.is_connected(_forget_row):
			rules.changed.connect(_forget_row)
	_rules = rules
	_gun = gun
	_rate = rate
	_plain = not GSNativeHooks.overridden(rules, GSWeaponRecoilRules, RULES_HOOKS, "shot trace") \
			and not GSNativeHooks.overridden(gun, GSWeaponHitscan, GUN_HOOKS, "shot trace")
	if _plain:
		var row: PackedFloat64Array = _rows.recoil_row(gun, b, rules, id)
		row[0] = float(rate)
		_plain = _native.set_gun(row)
	return _plain


func _forget_row() -> void:
	_gun = null


func _has_native() -> bool:
	if not _asked:
		_asked = true
		if ClassDB.class_exists(&"GSSimShotTrace") and GSAddonApi.build_level("gs_weapon") >= 54:
			if _rows == null:
				_rows = load("res://addons/gs_weapon/behaviour/gs_weapon_hitscan_native_shot.gd")
			_native = ClassDB.instantiate(&"GSSimShotTrace")
	return _native != null
