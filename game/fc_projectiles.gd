extends RefCounted

const FcGadgets := preload("fc_gadgets.gd")
const FcGrenadeCook := preload("fc_grenade_cook.gd")
const FcRocketJump := preload("fc_rocket_jump.gd")
const FcProjectileRows := preload("fc_projectile_rows.gd")

## Rockets and grenades in flight, and what happens where they land.
##
## [b]Why this file exists.[/b] The rocket launcher was once
## a `GSWeapon` with `delivery = PROJECTILE`, and gs-combat resolved one by recording
## an impact at `origin + direction * max_range` and applying the splash there. Max
## range was 220 metres, so every rocket in this game has detonated 220 metres away in
## the sky, through walls, hitting nobody. Nothing errored, no check failed, and the
## weapon simply did nothing for its whole life.
##
## gs-weapon returns a [GSWeaponSpawn] instead of pretending a rocket is a shot,
## which is what forced this file into existence. A spawn is an entity with a lifetime;
## somebody has to fly it.
##
## [b]It flies on the simulation tick, not on a frame.[/b] Everything here is a pure
## function of the tick count, so a server and a client reach the same impact, and a
## headless suite can fly a rocket into a wall with no rendering at all.
##
## [b]Lag compensation deliberately does not apply.[/b] A rocket takes a third of a
## second to cross a room, and by the time it arrives everybody already agrees where
## everybody is — rewinding the world for it would let a rocket hit somebody where they
## were, which is the one thing players notice immediately.
##
## [b]A client flies its own copies, and they decide nothing.[/b] The server tells every
## client about a launch (`FcEvents.Kind.LAUNCH`) and the client flies the same spawn
## through the same code against the same analytic map, so it sees the grenade arc and
## bounce where the server's does. Its combat manager is not the authority, so
## [method _detonate] resolves nothing there and only says where it went off.

## One projectile, mid-air, rolling, or stuck to something.
class Flying extends RefCounted:
	var spawn: GSWeaponSpawn = null
	## The gs-sim rows that fly it ([FcProjectileRows]) and its id there; null while the script does.
	## With rows, these three live there and only there.
	var rows: Object = null
	var row_id := 0
	var position: Vector3 = Vector3.ZERO:
		get: return position if rows == null else rows.call(&"position_of", row_id)
		set(value):
			position = value
			if rows != null: rows.call(&"set_position", row_id, value)
	var velocity: Vector3 = Vector3.ZERO:
		get: return velocity if rows == null else rows.call(&"velocity_of", row_id)
		set(value):
			velocity = value
			if rows != null: rows.call(&"set_velocity", row_id, value)
	var age_ticks: int = 0:
		get: return age_ticks if rows == null else rows.call(&"age_of", row_id)
		set(value):
			age_ticks = value
			if rows != null: rows.call(&"set_times", row_id, value, spawn.fuse_ticks, spawn.life_ticks)
	## Bounces on a fuse, and stops on whatever it touches with `sticks`.
	var sticks: bool = false
	## A fused grenade that goes off on first contact (the incendiary's `explode_on_impact`).
	var explodes: bool = false
	## Stopped: on the floor, or stuck. A stopped projectile is not swept.
	var resting: bool = false:
		get: return resting if not touches else rows.call(&"is_resting", row_id)
		set(value):
			resting = value
			if touches and value: rows.call(&"rest", row_id, null, Vector3.ZERO)
	## What a sticky stuck to, if it was a body that moves, and where on it.
	var stuck_to: Node3D = null
	var stuck_offset: Vector3 = Vector3.ZERO
	var bounces: int = 0:
		get: return bounces if not touches else rows.call(&"bounces_of", row_id)
		set(value):
			bounces = value
			if touches: rows.call(&"set_bounces", row_id, value)
	## The rows bounce it off the world and stop it there, and hold [member resting] and [member bounces].
	var touches: bool = false
	## Hitbox sets that held the launch point and that it passes through: team-mates the
	## thrower was standing inside. See [method FcProjectiles._passes_at_launch].
	var passes: Array = []
	## Every team-mate's body is left out for the whole flight, not only the ones it was
	## launched inside: the server's `mp_teammate_passthrough 2`. See [method FcProjectiles._passes_every_team_mate].
	var pass_all: bool = false
	## The fitted def that fired it, on the authority ([member FcProjectiles.def_of]); null elsewhere.
	## What says a missile carries the Rocketjump warhead.
	var def: GSWeaponDef = null

	## Hands it to gs-sim's rows.
	func enter(to: Object, id: int) -> void:
		var times := PackedInt64Array([age_ticks, spawn.fuse_ticks, spawn.life_ticks])
		to.call(&"add_spawn", id, position, velocity, times, spawn, not passes.is_empty())
		var stopped := resting
		var hops := bounces
		rows = to
		row_id = id
		touches = to.has_method(&"set_touch")
		if touches:
			if spawn.fuse_ticks > 0 and not explodes:
				to.call(&"set_touch", id, spawn.radius, sticks)
			bounces = hops
			resting = stopped
		push_contact()

	## Takes it back, as far as it has flown.
	func leave() -> void:
		if rows == null:
			return
		var from := rows
		var at := position
		var speed := velocity
		var age := age_ticks
		var stopped := resting
		var hops := bounces
		rows = null
		touches = false
		resting = stopped
		bounces = hops
		position = at
		velocity = speed
		age_ticks = age
		from.call(&"remove", row_id)

	## What a sweep decides besides its place: whether it stopped, and on whom, and whom it still passes through.
	func push_contact() -> void:
		if rows == null:
			return
		rows.call(&"set_passes", row_id, not passes.is_empty())
		if resting:
			rows.call(&"rest", row_id, stuck_to if is_instance_valid(stuck_to) else null, stuck_offset)


## The hand grenades [method _lob] gives an arm's arc.
const THROWN: Array[StringName] = [&"frag", &"flash", &"smoke", &"incendiary", &"sticky"]
## Degrees of upward lift on a level or upward throw, and the gravity on a grenade in flight as a share of the game's
## (`fc_grenade_loft`, `fc_grenade_gravity`). The gravity is a value the launch event carries exactly.
static var throw_loft := 9.0
static var throw_gravity := 0.549

## `fc_grenade_loft` and `fc_grenade_gravity` over [member throw_loft] and [member throw_gravity].
static func add_throw_cvars(add_cvar: Callable) -> void:
	var loft: GSConVar = add_cvar.call("fc_grenade_loft", str(throw_loft), "Degrees of upward lift a thrown grenade leaves with",
		GSConVar.FLAG_ARCHIVE)
	loft.with_range(0.0, 45.0).changed.connect(
		func(_old: String, new_value: String) -> void: throw_loft = new_value.to_float())
	var gravity: GSConVar = add_cvar.call("fc_grenade_gravity", str(throw_gravity), "Gravity on a thrown grenade, as a share of the game's",
		GSConVar.FLAG_ARCHIVE)
	gravity.with_range(0.1, 2.0).changed.connect(
		func(_old: String, new_value: String) -> void: throw_gravity = new_value.to_float())

## FC's `GSGrenadeRules` defaults: its own stop rules (`sv_grenade_rest_speed`, `sv_grenade_max_bounces`, set by name
## since both fields are level 27), and a steel body on the ground, which knocks a few times, then slides and rolls on.
# hot-script: rules built at setup, never per tick
static func default_grenade_rules() -> GSGrenadeRules:
	var rules := GSGrenadeRules.new()
	rules.set(&"rest_speed", REST_SPEED)
	rules.set(&"max_bounces", float(MAX_BOUNCES))
	rules.bounce = 0.4
	rules.friction = 0.78
	return rules
## How much speed a fused grenade keeps off a bounce, into the surface and along it, when there are no
## [member grenade_rules] or fc-weapons is below level 27: the fallback. With them, `sv_grenade_bounce` and
## `sv_grenade_friction` decide.
##
## Low into it, because a grenade that comes back off a wall at the speed it went in reads
## as rubber; higher along it, so it still rolls into a room rather than dropping dead at
## the door it was thrown through.
const RESTITUTION := 0.35
const SURFACE_KEEP := 0.7

## Below this it stops on a floor rather than hopping on the spot. Metres per second. FC's default for
## `sv_grenade_rest_speed`.
const REST_SPEED := 1.2

## Bounces before it simply stops; FC's default for `sv_grenade_max_bounces` (0 there = unlimited). A grenade wedged in a corner otherwise bounces between
## two walls for its whole fuse, and a sweep per bounce is a sweep per tick.
const MAX_BOUNCES := 12

## Seconds a thrown grenade ignores its thrower (8 ticks at 66; the same time at any rate), against one tick for a rocket.
## Longer, because a grenade lobbed while running forward is overtaken by its thrower's own hull on the second or third tick, and then bounces off their face.
const THROWER_GRACE_SEC := 0.12
## The longest a projectile keeps passing through its own shooter while it is still inside their body (see [method _sweep]).
const SHOOTER_INSIDE_MAX_SEC := 0.5

## How far off the surface it struck an impact goes off, in metres: enough that the splash's line-of-sight rays
## start in the air (see [method _off_surface]).
const IMPACT_LIFT := 0.05


var _live: Array[Flying] = []
var _combat: GSCombatManager = null
var _gravity: float = 20.0
## Seconds a tick lasts, as the last [method tick] was given it.
var _tick_seconds: float = 1.0 / 66.0
var _rows: FcProjectileRows = null

## `func() -> Object`: gs-sim's shot walker with every hitbox set posed for now, or null when it cannot hold them
## (FcNativeShots.posed). Invalid leaves every projectile to the script.
var posed_shots: Callable = Callable()

## What the [code]sticks[/code] param is read from: a spawn carries the weapon's id and
## the definition carries the rule. Null leaves every fused spawn a bouncer.
var catalogue: GSWeaponCatalogue = null

## Where an entity's shots really start, or null: the game's answer, for
## [method _detonate]. See there for why a projectile layer has to ask.
var origin_of: Callable = Callable()

## `sv_grenade_*`: how a fused grenade bounces, rolls and stops (fc-weapons' `GSGrenade` bounce helpers, level 27).
## Null, or an older fc-weapons, keeps the constants above.
var grenade_rules: GSGrenadeRules = null

## `sv_rocket_*` (`AwRocketRules`, level 27), or null: the Rocketjump's self-damage and launch.
var rocket_rules: RefCounted = null

## The fitted def an entity is firing, `func(spawn) -> GSWeaponDef`, or invalid: read once at launch on the
## authority, so a missile knows it carries the Rocketjump warhead.
var def_of: Callable = Callable()

## Throws a shooter off their own blast, `func(entity_id, def, at) -> void`, or invalid. Called on the authority
## after a launcher's missile has resolved its splash.
var launch_owner: Callable = Callable()

## Emitted where a projectile went off, for an effect and a sound.
signal detonated(at: Vector3, spawn: GSWeaponSpawn)

## Emitted when one is launched, for whoever tells clients about it.
signal launched(spawn: GSWeaponSpawn)

var gadgets := FcGadgets.new()


func setup(combat: GSCombatManager, gravity: float = 20.0) -> void:
	_combat = combat
	_gravity = gravity


## Takes everything a tick of weapon use produced.
func accept(outcome: GSWeaponOutcome) -> void:
	for spawn in outcome.spawns:
		launch(spawn)


## A hand grenade leaves with an arm's lift and falls slower than a jumping player, so it can be thrown high without
## being fired like a shot. Only the authority does it; the spawn it sends carries the result.
func _lob(spawn: GSWeaponSpawn) -> void:
	if spawn.fuse_ticks <= 0 or not THROWN.has(spawn.id) or spawn.meta.has(&"dropped"):
		return
	spawn.gravity_scale = throw_gravity
	var speed := spawn.velocity.length()
	if speed < 0.1:
		return
	var flat := Vector2(spawn.velocity.x, spawn.velocity.z)
	var pitch := atan2(spawn.velocity.y, flat.length())
	# Looking down, at your feet or round a corner, nothing is lifted.
	var lift := deg_to_rad(throw_loft) * clampf(1.0 + pitch / deg_to_rad(30.0), 0.0, 1.0)
	var up := minf(pitch + lift, deg_to_rad(88.0))
	var along := flat.normalized() * cos(up)
	spawn.velocity = Vector3(along.x, sin(up), along.y) * speed


func launch(spawn: GSWeaponSpawn) -> void:
	if _combat != null and _combat.is_authority:
		_lob(spawn)
	var f := Flying.new()
	f.spawn = spawn
	f.position = spawn.origin
	f.velocity = spawn.velocity
	f.sticks = _sticks(spawn)
	f.explodes = _explodes(spawn)
	f.passes = _passes_at_launch(spawn)
	f.pass_all = _passes_every_team_mate()
	if def_of.is_valid() and _combat != null and _combat.is_authority:
		f.def = def_of.call(spawn)
	_live.append(f)
	launched.emit(spawn)


## Whether the rules say a shot passes through every team-mate in its line
## ([code]GSDamageRules.pass_through_team_mates[/code], `mp_teammate_passthrough 2`). Then
## [method _passes_at_launch] already holds every team-mate's body, and the sweep keeps them
## out for the whole flight instead of dropping each once the projectile has left it, so a
## rocket goes on past a friend down the corridor as a bullet does. Its splash is not a
## sweep and still reaches team-mates under friendly fire.
##
## Read by name, because a host whose gs-combat predates the field must still load this.
func _passes_every_team_mate() -> bool:
	if _combat == null or _combat.rules == null:
		return false

	var everywhere: Variant = _combat.rules.get(&"pass_through_team_mates")
	return everywhere == true


## The bodies a projectile launched at [param spawn]'s origin passes through: gs-combat's
## answer for a shot from the same muzzle, so the policy is written once.
##
## [b]Why.[/b] Team-mates do not collide in this game, so two of them can stand in one
## place, and the launch point is then inside the friend's hitboxes. A ray that starts
## inside a hitbox hits it at 0 m: every rocket fired from there went off in the friend at
## the muzzle, with its splash back on the shooter, and a grenade bounced off them. gs-combat
## leaves such a team-mate out of a gun's trace ([code]GSCombatManager.pass_through_sets[/code],
## governed by [code]GSDamageRules.pass_through_team_mate_at_muzzle[/code] and
## [code]pass_through_fn[/code]); the flight sweep below is a trace of its own and has to ask
## the same question. An enemy holding the launch point is not in the answer, so it is
## still hit at 0 m.
##
## Called by name because a delivered pack runs on the host's gs-combat, and one older
## than the method must still load this file; there it is the old behaviour.
func _passes_at_launch(spawn: GSWeaponSpawn) -> Array:
	if _combat == null or not _combat.has_method(&"pass_through_sets"):
		return []

	var shot := GSShot.make(spawn.id, spawn.owner_entity, spawn.tick, 0)
	shot.origin = spawn.origin
	return Array(_combat.call(&"pass_through_sets", shot))


func _explodes(spawn: GSWeaponSpawn) -> bool:
	var def := catalogue.get_def(spawn.id) if catalogue != null else null
	return def != null and bool(def.params.get(&"explode_on_impact", false))


func _sticks(spawn: GSWeaponSpawn) -> bool:
	if spawn.meta.has(&"sticks"):
		return bool(spawn.meta[&"sticks"])

	if catalogue == null:
		return false

	var def := catalogue.get_def(spawn.id)
	return def != null and bool(def.params.get(&"sticks", false))


func live_count() -> int:
	return _live.size()


## Everything in the air or on the ground, for a client to draw.
func flying() -> Array[Flying]:
	return _live


## Every rocket in the air, as `[position, splash_radius]`. What the horde turns into a
## danger its monsters can hear and get out from under.
func in_flight() -> Array:
	var out: Array = []

	for f in _live:
		out.append([f.position, f.spawn.splash_radius])

	return out


func clear() -> void:
	_leave_rows()
	_live.clear()


## A spawn's fuse or life was rewritten (the tick rate changed): gs-sim's rows hold their own copy.
func times_changed() -> void:
	for f in _live:
		f.age_ticks = f.age_ticks


func _leave_rows() -> void:
	for f in _live:
		f.leave()


## Advances every projectile one tick and detonates the ones that are due.
##
## Iterated backwards so a detonation can remove its own entry without the loop
## skipping the next one, which is the classic way this kind of list loses an element.
##
## [b]Two kinds of spawn, told apart by the fuse.[/b] A spawn with no fuse — the
## launcher's — goes off on contact. A spawn with one — a grenade — goes off when the fuse
## runs out, wherever it has got to, and contact only changes where that is: a frag
## bounces and rolls, a sticky stops dead on the first thing it touches. This file
## knew only the first kind, so a thrown grenade would have gone off on the first wall it
## met, and one cooked in the hand floated where it was for twelve seconds.
func tick(delta: float) -> void:
	_tick_seconds = maxf(delta, 0.0001)
	if _live.is_empty():
		return
	if posed_shots.is_valid() and FcProjectileRows.available():
		var shots: Object = posed_shots.call()
		if shots != null:
			_tick_rows(delta, shots)
			return
	_leave_rows()
	var damp := _damp(delta)
	for i in range(_live.size() - 1, -1, -1):
		var f: Flying = _live[i]
		f.age_ticks += 1

		if _due(f):
			_detonate(f, f.position)
			_live.remove_at(i)
			continue

		if f.resting:
			_follow(f)
		else:
			if f.spawn.gravity_scale > 0.0:
				f.velocity.y -= _gravity * f.spawn.gravity_scale * delta

			if f.spawn.fuse_ticks > 0:
				f.velocity *= damp

			if _advance(f, delta):
				_live.remove_at(i)
				continue

		if f.age_ticks >= f.spawn.life_ticks:
			_detonate(f, f.position)
			_live.remove_at(i)


## The same tick with gs-sim flying the ones that meet nothing. Its one difference: those have all moved before any of this
## tick's detonations, which push players about but never a projectile.
func _tick_rows(delta: float, shots: Object) -> void:
	if _rows == null:
		_rows = FcProjectileRows.new()
	for f in _live:
		if f.rows == null:
			f.enter(_rows.native, _rows.next_id())
	if _bounce_helpers():
		_rows.set_bounce(grenade_rules.bounce, grenade_rules.friction, grenade_rules.rest_speed, int(grenade_rules.max_bounces))
	else:
		_rows.set_bounce(RESTITUTION, SURFACE_KEEP, REST_SPEED, MAX_BOUNCES)
	var acts := _rows.tick(delta, _gravity, _damp(delta), shots, _combat.trace if _combat != null else null)
	for k in range(0, acts.size(), 2):
		var i := acts[k]
		# A detonation that ended the round cleared the list.
		if i >= _live.size():
			return
		var f: Flying = _live[i]
		var gone := false
		if acts[k + 1] == FcProjectileRows.SWEEP:
			gone = _advance(f, delta)
			if not gone:
				f.push_contact()
		if not gone and (acts[k + 1] != FcProjectileRows.SWEEP or f.age_ticks >= f.spawn.life_ticks):
			_detonate(f, f.position)
			gone = true
		if gone:
			f.leave()
			_live.erase(f)


## What a fused projectile keeps of its speed over a tick: `sv_grenade_damping`, 1 without it.
func _damp(delta: float) -> float:
	if not _bounce_helpers() or grenade_rules.damping <= 0.0:
		return 1.0
	return float(_grenade_script.call(&"damp_factor", grenade_rules, delta))


## A client ends its copy of the mine the server blew: [param owner]'s of [param id] nearest [param at].
func blow(id: StringName, owner: int, at: Vector3) -> void:
	var best: Flying = null
	for f in _live:
		if f.spawn.id == id and f.spawn.owner_entity == owner and (best == null or f.position.distance_squared_to(at) < best.position.distance_squared_to(at)):
			best = f
	if best != null:
		best.position = at
		_live.erase(best)
		_detonate(best, at)
		best.leave()


## Sweeps one tick of flight and moves, bounces or sets it off. True when it went off.
func _advance(f: Flying, delta: float) -> bool:
	var step := f.velocity * delta
	var hit := _sweep(f, step)
	if hit == null:
		f.position += step
	elif f.spawn.fuse_ticks <= 0 or f.explodes:
		_detonate(f, _off_surface(hit))
		return true
	else:
		_touch(f, hit)
	return false


## Where an impact goes off: [param hit]'s point, lifted [constant IMPACT_LIFT] off the surface it struck.
##
## [b]A rocket into the floor hurt nobody.[/b] Splash needs a line of sight from the blast to each body, and a ray
## that starts exactly on the floor is blocked by that floor: a missile at somebody's feet did no splash at all,
## the shooter's included.
func _off_surface(hit: GSHitbox.Hit) -> Vector3:
	if hit.normal == Vector3.ZERO:
		return hit.point
	return hit.point + hit.normal.normalized() * IMPACT_LIFT


## Whether [param f] goes off this tick without touching anything.
##
## A fused spawn whose fuse has run out, and one with no fuse AND no speed: the shape
## gs-weapon gives a grenade cooked past its fuse — "no velocity, no fuse, at the
## carrier's own position" — which means now.
func _due(f: Flying) -> bool:
	if f.spawn.fuse_ticks > 0:
		return f.age_ticks >= f.spawn.fuse_ticks

	return f.age_ticks <= 1 and f.velocity == Vector3.ZERO


## A fused projectile met something: stick to it or bounce off it.
func _touch(f: Flying, hit: GSHitbox.Hit) -> void:
	var normal := hit.normal

	if normal.length_squared() < 0.0001:
		normal = -f.velocity.normalized()

	# Just off the surface, so the next sweep does not start inside it.
	f.position = hit.point + normal * maxf(f.spawn.radius, 0.02)

	if f.sticks:
		f.velocity = Vector3.ZERO
		f.resting = true

		# A body that moves takes it with them: thrown at a person, it is on the person.
		var body := _body_of(hit)
		if body != null:
			f.stuck_to = body
			f.stuck_offset = f.position - body.global_position
		return

	f.bounces += 1
	var on_floor := normal.y > 0.7
	var stops := false

	if _bounce_helpers():
		f.velocity = _grenade_script.call(&"bounce_velocity", f.velocity, normal, grenade_rules)
		# Slow stops it on a floor only: a grenade crawling down a wall still falls.
		var cap := int(grenade_rules.max_bounces)
		stops = bool(_grenade_script.call(&"settles", f.velocity, f.bounces, grenade_rules)) if on_floor \
			else (cap >= 1 and f.bounces >= cap)
	else:
		var into := f.velocity.dot(normal)
		var along := f.velocity - normal * into
		f.velocity = along * SURFACE_KEEP - normal * into * RESTITUTION
		stops = (on_floor and f.velocity.length() < REST_SPEED) or f.bounces >= MAX_BOUNCES

	# Stops on a floor once it is slow, or anywhere once it has bounced enough.
	if stops:
		f.velocity = Vector3.ZERO
		f.resting = true


## fc-weapons' `GSGrenade` with its bounce helpers, loaded once; static so every map's layer shares it.
static var _grenade_script: Script = null


## Whether the bounce comes from [member grenade_rules] through `GSGrenade`'s helpers (level 27).
func _bounce_helpers() -> bool:
	if grenade_rules == null or GSAddonApi.build_level("fc_weapons") < FcRocketJump.MIN_LEVEL:
		return false
	if _grenade_script == null:
		_grenade_script = load("res://addons/gs_weapon/grenade/gs_grenade.gd") as Script
	return _grenade_script != null


## Keeps a stuck projectile on the body it stuck to.
func _follow(f: Flying) -> void:
	if f.stuck_to == null:
		return

	if not is_instance_valid(f.stuck_to) or not f.stuck_to.is_inside_tree():
		f.stuck_to = null
		return

	f.position = f.stuck_to.global_position + f.stuck_offset


## The node a hit belongs to, if it was a hitbox rather than the world.
func _body_of(hit: GSHitbox.Hit) -> Node3D:
	if hit.blocked or hit.hitbox == null:
		return null

	var set_node := hit.hitbox.get_parent()
	return set_node as Node3D if set_node is Node3D else null


## Traces one tick of flight. Returns what it hit, or null.
##
## [b]A swept segment rather than a point test.[/b] A rocket at 44 m/s moves 69 cm in a
## tick at 64 Hz, and a wall is thinner than that: testing only the end point lets a
## rocket pass through geometry roughly one time in three, which presents as the weapon
## being unreliable rather than as a bug in a trace.
func _sweep(f: Flying, step: Vector3) -> GSHitbox.Hit:
	if _combat == null or _combat.trace == null:
		return null

	var distance := step.length()

	if distance <= 0.0:
		return null

	var shooter := _combat.hitboxes_of(f.spawn.owner_entity)
	# Not the person who fired it, at first, or every rocket detonates in the shooter's
	# face. After that it may.
	var grace := 1 if f.spawn.fuse_ticks <= 0 else maxi(1, roundi(THROWER_GRACE_SEC / _tick_seconds))
	var excluded: Array = [shooter] if shooter != null and f.age_ticks <= grace else []

	# [b]Running or surfing, the rocket went off inside the shooter.[/b] The shooter's boxes move on at their own speed while the missile leaves the
	# muzzle at its own; past the grace they still hold the missile's position, so the sweep hit them at 0 m. Keep the shooter out for as long as the
	# missile is inside them, bounded so a rocket cannot ride in a body forever.
	if shooter != null and excluded.is_empty() and float(f.age_ticks) * _tick_seconds <= SHOOTER_INSIDE_MAX_SEC \
			and shooter.has_method(&"contains_point") and bool(shooter.call(&"contains_point", f.position)):
		excluded.append(shooter)

	# Team-mates it was launched inside, for the same grace and then for as long as it is
	# still inside them: a rocket aimed down through a friend's chest is in their boxes for
	# more than one step. Once out, a body is dropped for good and may be hit like any other.
	for i in range(f.passes.size() - 1, -1, -1):
		var set_node = f.passes[i]
		if not is_instance_valid(set_node):
			f.passes.remove_at(i)
		elif f.pass_all or f.age_ticks <= grace or set_node.contains_point(f.position):
			excluded.append(set_node)
		else:
			f.passes.remove_at(i)

	_combat.trace.exclude = excluded

	var hit := _combat.trace.ray(
		f.position, step / distance, distance, _combat.hitbox_sets()
	)

	_combat.trace.exclude = []

	return hit if hit.ok() else null


## Turns an arrival into an ordinary [GSShot] with a splash, and lets gs-combat do
## the rest — the same falloff, friendly fire and armour rules as every other hit.
func _detonate(f: Flying, at: Vector3) -> void:
	if _combat != null and _combat.is_authority:
		var shot := GSShot.make(f.spawn.id, f.spawn.owner_entity, f.spawn.tick, 0)
		shot.origin = at
		shot.direction = f.velocity.normalized() if f.velocity != Vector3.ZERO else Vector3.DOWN
		shot.damage = 0.0
		shot.damage_type = f.spawn.damage_type
		shot.splash_type = f.spawn.damage_type
		var rocketjump := f.spawn.fuse_ticks <= 0 and FcRocketJump.is_rocketjump(f.def) and rocket_rules != null

		# The Rocketjump's own blast hurts its shooter by `sv_rocket_jump_self_damage_scale` of the usual.
		if rocketjump:
			var base: GSDamageType = shot.splash_type if shot.splash_type != null else _combat.damage_type(&"")
			shot.splash_type = FcRocketJump.self_scaled_type(
				base, FcRocketJump.self_damage_scale(f.def, rocket_rules)
			)
		shot.splash_radius = f.spawn.splash_radius
		shot.splash_damage = f.spawn.splash_damage
		shot.splash_hurts_owner = true
		shot.max_range = 0.0
		# The impact is where it landed. Set by hand rather than traced, because the
		# trace already happened: this is the answer, not the question.
		shot.impacts = [at]
		shot.pellets = [shot.direction]

		# [b]The blast is where it landed, and gs-combat had to be stopped moving it.[/b]
		# `resolve_shot` corrects a shot's origin to where it believes the attacker is
		# whenever the two are more than `max_origin_error` apart — right for a gun, whose
		# shot must leave the shooter — and then re-traces, clearing the impacts set
		# above. With `max_range` 0 the trace ends where it starts, so every rocket and
		# grenade that went off more than 2.5 m from its owner exploded in the OWNER'S
		# FACE: the launcher hurt nobody but the person firing it, for as long as it had
		# existed, and a frag thrown fifteen metres took half its damage off the thrower.
		# The believed
		# origin is pinned to the blast for this one resolution and put back after.
		var eye: Variant = origin_of.call(f.spawn.owner_entity) if origin_of.is_valid() else null

		if eye is Vector3:
			_combat.set_authoritative_origin(f.spawn.owner_entity, at)

		_combat.resolve_shot(shot)

		if eye is Vector3:
			_combat.set_authoritative_origin(f.spawn.owner_entity, eye)

		# Cooked too long: the holder gets all of it, whatever the falloff and armour would leave of the splash.
		if f.spawn.splash_damage > 0.0 and FcGrenadeCook.went_off_in_hand(f.spawn):
			var own := GSDamage.make(f.spawn.owner_entity, f.spawn.owner_entity, FcGrenadeCook.IN_HAND_DAMAGE, f.spawn.damage_type)
			own.tick = f.spawn.tick
			var _taken: GSDamage = _combat.apply_damage(own)

		# A launcher's missile throws its own shooter: the Rocketjump always, a plain one by
		# `sv_rocket_plain_jump_scale` (0 = never, which `AwRocketJump` answers by leaving them be).
		if f.spawn.fuse_ticks <= 0 and f.def != null and rocket_rules != null and launch_owner.is_valid():
			launch_owner.call(f.spawn.owner_entity, f.def, at)

	detonated.emit(at, f.spawn)


func describe() -> Dictionary:
	var resting := 0
	for f in _live:
		if f.resting:
			resting += 1
	return {"live": _live.size(), "resting": resting}

