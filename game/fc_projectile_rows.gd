extends RefCounted

## Rockets and grenades flown in gs-sim ([code]GSSimFlights[/code]); it names the few [FcProjectiles] must sweep or set off.
## Grenades bounce on the world there too with [code]set_touch[/code]. Behind `sv_native_projectiles`; off, or with an
## older gs-sim, the script loop flies them all.

const FcGlassTrace := preload("fc_glass_trace.gd")

const CHANNEL := "fc.projectiles"
const CLASS := &"GSSimFlights"
## The class's level this file is written for.
const API := 1
## Metres a second into the floor below which a grenade rolls, and the speed it keeps each contact.
const ROLL_IMPACT := 2.5
const ROLL_KEEP := 0.93

## What [method tick] says of a projectile (the class's constants).
const DUE := 1
const SWEEP := 2
const OVER := 3

static var enabled := true
static var _checked := false
static var _ok := false

var native: Object = null
var _next_id := 0
var _trace: GSTrace = null
var _blocked_fn: Callable
var _touches := false
# What the rows were last told of a bounce.
var _bounce := -1.0
var _friction := -1.0
var _rest_speed := -1.0
var _max_bounces := -1


static func bind_cvars(add_cvar: Callable) -> void:
	add_cvar.call("sv_native_projectiles", "1" if enabled else "0", "Fly rockets and grenades in gs-sim until one meets something (needs GSSimFlights); 0 flies them in script, to the same impacts.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_enabled)


static func _set_enabled(_old: String, new_value: String) -> void:
	enabled = new_value.to_float() >= 0.5


## Whether the switch is on and the library has the class at this file's level; what is missing is said once.
static func available() -> bool:
	if not enabled:
		return false
	if not _checked:
		_checked = true
		var have: int = ClassDB.class_get_integer_constant(CLASS, &"API") if ClassDB.class_exists(CLASS) else 0
		_ok = have == API and ClassDB.class_has_method(CLASS, &"add_spawn")
		if not _ok:
			GSLog.warn(CHANNEL, "sv_native_projectiles needs %s API %d (have %d); projectiles fly in script" % [CLASS, API, have])
	return _ok


func _init() -> void:
	native = ClassDB.instantiate(CLASS)
	_blocked_fn = _blocked
	_touches = native.has_method(&"set_touch")
	# A grenade too slow to hop off the floor rolls along it (gs-sim 155).
	if native.has_method(&"set_roll"):
		native.call(&"set_roll", ROLL_IMPACT, ROLL_KEEP)


## The id of the next projectile handed over.
func next_id() -> int:
	_next_id += 1
	return _next_id


## How a grenade bounces and stops; told on when it changes.
func set_bounce(bounce: float, friction: float, rest_speed: float, max_bounces: int) -> void:
	if not _touches or (bounce == _bounce and friction == _friction and rest_speed == _rest_speed and max_bounces == _max_bounces):
		return
	_bounce = bounce
	_friction = friction
	_rest_speed = rest_speed
	_max_bounces = max_bounces
	native.call(&"set_bounce", bounce, friction, rest_speed, max_bounces)


## Flies every row one tick: `[index, what]` pairs, last launched first. [param shots] has the hitbox sets posed for now.
func tick(delta: float, gravity: float, damp: float, shots: Object, trace: GSTrace) -> PackedInt32Array:
	_trace = trace
	var space: PhysicsDirectSpaceState3D = null
	var mask := 0
	var rids: Array[RID] = []
	var blocked := Callable()
	var observer := Callable()
	if trace != null:
		observer = trace.ray_observer
		if _plain_physics(trace):
			var world := trace.get(&"_world") as World3D
			space = world.direct_space_state if world != null else null
			mask = trace.get(&"collision_mask")
			rids.assign(trace.get(&"exclude_rids"))
		else:
			blocked = _blocked_fn
	var acts: PackedInt32Array = native.call(&"tick", delta, gravity, damp, shots, space, mask, rids, blocked, observer)
	_trace = null
	return acts


## Whether a world ray of [param trace] is one plain query of its space, which gs-sim can make itself.
func _plain_physics(trace: GSTrace) -> bool:
	var kind: Script = trace.get_script()
	if kind == GSTracePhysics:
		return true
	var glass := trace as FcGlassTrace
	return glass != null and kind == FcGlassTrace and (glass.glass == null or glass.glass.glass_mask == 0)


## The world ray of any other trace (an analytic map, or one whose mask depends on where the ray starts): empty for a
## miss, else the contact's point and normal, so gs-sim bounces and rolls a grenade off it as off the space.
func _blocked(from: Vector3, direction: Vector3, distance: float) -> PackedVector3Array:
	var hit := _trace._world_ray(from, direction, distance)
	return PackedVector3Array([hit.point, hit.normal]) if hit.ok() else PackedVector3Array()
