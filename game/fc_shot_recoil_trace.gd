extends RefCounted

## Where a drawn body's bullets went off its view, rebuilt on this client so its tracer follows the bullet, not the view.

## The most rounds one frame may rebuild (a hitch is not a 4000-round burst).
const MAX_SHOTS := 8

var _state := {}
var _id: StringName = &""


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
	if def.id != _id:
		_id = def.id
		_state.clear()
	var rate := maxi(Engine.physics_ticks_per_second, 1)
	var now := int(Time.get_ticks_msec() * rate / 1000)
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

