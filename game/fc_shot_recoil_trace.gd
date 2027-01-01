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


## What gs-sim's `GSSimFiredQueue` is told of the gun [param id]: nothing with no recoil pattern, one number when a script
## works it out ([method turned]: an overridden hook, or a body whose own behaviour does not hold the gun), else the row and
## the gun's interval in ticks. [param stale] is called when the rules change.
static func load_row(id: StringName, catalogue: GSWeaponCatalogue, arsenal: GSWeaponArsenal, stale: Callable) -> PackedFloat64Array:
	var rules := GSWeaponRecoilRules.of(arsenal)
	var def := catalogue.get_def(id) if catalogue != null and catalogue.has(id) else null
	var b := def.tuning as GSWeaponBallistics if def != null else null
	if rules == null or b == null:
		return PackedFloat64Array()
	if not rules.changed.is_connected(stale):
		rules.changed.connect(stale)
	var gun := _behaviour_for(arsenal, def) as GSWeaponHitscan
	if gun == null or GSNativeHooks.overridden(rules, GSWeaponRecoilRules, RULES_HOOKS, "shot trace") \
			or GSNativeHooks.overridden(gun, GSWeaponHitscan, GUN_HOOKS, "shot trace"):
		return PackedFloat64Array([1.0])
	if _rows == null:
		_rows = load("res://addons/gs_weapon/behaviour/gs_weapon_hitscan_native_shot.gd")
	var row: PackedFloat64Array = _rows.recoil_row(gun, b, rules, def.id)
	row[0] = float(maxi(Engine.physics_ticks_per_second, 1))
	row.append(float(maxi(def.use_interval_ticks, 1)))
	return row


## [param arsenal]'s own behaviour when it holds [param def], else null.
# hot-script: rules runs when a gun's recoil row is loaded, or for an overridden recoil. Per-tick work here: WRITE IT IN RUST.
static func _behaviour_for(arsenal: GSWeaponArsenal, def: GSWeaponDef) -> Object:
	var slot: GSWeaponSlot = arsenal.current()
	return slot.behaviour if slot != null and slot.behaviour != null and slot.behaviour.def == def else null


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
	var behaviour := _behaviour_for(arsenal, def)
	var rate := maxi(Engine.physics_ticks_per_second, 1)
	var now := int(Time.get_ticks_msec() * rate / 1000)
	if def.id != _id:
		_id = def.id
		_state.clear()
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
