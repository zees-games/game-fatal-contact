extends Node3D

const FcProjectiles := preload("fc_projectiles.gd")

## Every rocket and grenade the game is flying, drawn. Client side.
##
## [b]Nothing drew them, offline or connected.[/b] `FcProjectiles` flew every rocket
## correctly on the authority and the only thing anybody saw was the splash damage — a
## launcher that fired nothing visible and a grenade that was a number going down. This
## reads the same list the simulation advances, once a frame, and moves one node per
## entry; it writes nothing back, so dropping it changes no outcome.
##
## A grenade is its own model from fc-weapons' art table, turned and scaled the way
## the pack draws it in a hand. A launcher's round is the launcher's own missile
## (`AwMissileArt`, fc-weapons level 27) with a glow at its tail; anything without one, or
## an older pack, is a small hot sphere with a light, which is also what reads at forty metres. On a networked client the list is the copies the server's LAUNCH
## events started, flown by `FcNetBridge.client_tick`.

## The round's radius in metres, and its glow.
const ROUND_RADIUS := 0.11
const ROUND_COLOUR := Color(1.0, 0.62, 0.22)

## fc-weapons' per-launcher missile art and the level that has it.
const MISSILE_ART := "res://addons/fc_weapons/art/aw_missile_art.gd"
const MISSILE_LEVEL := 27

## A grenade's fuse light.
const FUSE_COLOUR := Color(1.0, 0.18, 0.12)
## A round's light reaches every render layer but 20, the first-person hands' (`AwViewModel.view_layer`): a grenade leaves
## the eye, and its fuse painted the whole glove orange on each throw.
const WORLD_LIGHT_MASK := 0xFFFFF & ~(1 << 19)

## The layer whose list is drawn. Re-pointed by the client whenever the game builds a new
## one, which a map change does.
var projectiles: FcProjectiles = null
## Entity id -> where that entity's gun muzzle is now (a Vector3), or null; set by the client. A missile is launched
## from the shooter's eye, so it is drawn leaving the muzzle and easing onto its true path over [constant MUZZLE_EASE].
var muzzle_of: Callable = Callable()
const MUZZLE_EASE := 0.18
## A round is not drawn while it eases out within this many metres of the camera: your own rocket's tail sits at the eye when
## its nose is at the muzzle, and its nozzle and flame filled half the screen.
const NEAR_HIDE := 1.8
const TRAIL_AMOUNT := 120
const TRAIL_LIFETIME := 1.1
const TRAIL_PUFF := 0.7
## Half the length one frame of flight covers: puffs are born along it, so the trail is a line and not a bead a frame.
const TRAIL_SPREAD := 0.4
const PUFF_TEXTURE := preload("../scenes/fx/smoke_puff.png")
## A round left the muzzle at [param at], flying along [param direction] (a rocket; the client draws the backblast from it).
signal launched(at: Vector3, direction: Vector3, weapon_id: StringName)
## A fused round struck something or is rolling (gs-sim's reading of its flight): [param heard] is the speed into it,
## or below 0 the speed it rolls at; [param away] points off the surface.
signal knocked(at: Vector3, heard: float, away: Vector3)
## Entry -> its launch offset (muzzle minus true origin) and the seconds it has been drawn.
var _from_muzzle: Dictionary = {}
## Entry -> its GSSimRoundView (gs-sim), which places the drawn node each frame and eases it off the muzzle; empty without the
## class, and the script below does the same.
var _views: Dictionary[FcProjectiles.Flying, Object] = {}
var _native: bool = ClassDB.class_exists(&"GSSimRoundView")

## One drawn node per flying entry, keyed by the entry.
var _drawn: Dictionary = {}
## What [method present] reads with no [member projectiles]: every drawn round is released (never added to).
var _none: Array[FcProjectiles.Flying] = []

## Radius, in metres, of the motor's flame at its clear rim (the hot core is about half of it). Small, so the 9 cm round's
## own shape shows from behind: at 0.12 the glow covered its tail and fins.
const FLAME_RADIUS := 0.055
## How far behind the round's middle the flame sits: at the rocket's nozzle (it is 0.44 m long).
const FLAME_BACK := 0.25
var _round_mesh: SphereMesh = null
var _round_material: StandardMaterial3D = null
var _missile_art: Script = null
## Weapon id -> [motor rounds, fused rounds]: the whole drawn nodes (model or missile, light, flame, trail) kept off the tree for
## that weapon's next shot. A landed round is taken back, so only the first of a kind builds anything, and [method warm_rounds] builds
## that one under the loading cover.
var _spares: Dictionary = {}
## The motor's flame and smoke-trail meshes, built once and shared by every rocket: one material each, so one pipeline each.
var _flame_mesh: QuadMesh = null
## Landed rockets still smoking: the drawn node -> seconds left of its trail.
var _landed: Dictionary[Node3D, float] = {}  # freed-key: allow this view's own nodes, parked and never freed
var _trail_mesh: QuadMesh = null
var _trail_grow: Curve = null
var _trail_fade: Gradient = null
## Weapon ids whose missile could not be built, so they are not tried again.
var _missile_failed: Dictionary = {}


func _notification(what: int) -> void:
	# The kept rounds are off the tree, so nothing else frees them.
	if what == NOTIFICATION_PREDELETE:
		for kinds: Variant in _spares.values():
			for spare: Variant in kinds:
				for node: Variant in spare:
					(node as Node).free()
		_spares.clear()


func _ready() -> void:
	# Top level, so the world's position is the only one: a parent that moved would carry
	# every grenade in the air with it.
	top_level = true
	if GSAddonApi.build_level("fc_weapons") >= MISSILE_LEVEL:
		_missile_art = load(MISSILE_ART) as Script


func _process(delta: float) -> void:
	present(delta)


## Moves every drawn node to where its entry is, adding and freeing as they come and go.
## Public so a suite can step it with no frame.
# native-twin: GSSimRoundView.step
func present(delta: float = 0.0) -> void:
	var live: Array[FcProjectiles.Flying] = projectiles.flying() if projectiles != null else _none
	if not _landed.is_empty():
		_fade_landed(delta)
	if live.is_empty() and _drawn.is_empty():
		return

	for f: FcProjectiles.Flying in live:
		var node: Node3D = _drawn.get(f)
		var fresh := node == null

		if fresh:
			node = _take(f.spawn.id, f.spawn.fuse_ticks > 0)
			add_child(node)
			# A kept rocket's trail still holds the last flight's puffs, in world space: start it clean.
			if node.has_meta(&"trail"):
				(node.get_meta(&"trail") as CPUParticles3D).restart()
			_drawn[f] = node
			if _native:
				var made: Object = ClassDB.instantiate(&"GSSimRoundView")
				made.call(&"bind", node, node.get_meta(&"trail") if node.has_meta(&"trail") else null, TRAIL_SPREAD, FLAME_BACK)  # perf-lint: allow dynamic_call once a new round
				_views[f] = made
			_note_muzzle_start(f)

		if _native:
			var heard: Variant = _views[f].call(&"step", f.position, f.velocity, f.spawn.fuse_ticks > 0, f.resting, fresh, NEAR_HIDE, delta)  # perf-lint: allow dynamic_call gs-sim by name, one call a round
			if heard is float and heard != 0.0:
				knocked.emit(f.position, heard, _views[f].call(&"impact_normal"))  # perf-lint: allow all only on a knock or a few rolls a second a grenade
			continue

		var was := node.global_position
		node.global_position = f.position + _muzzle_offset(f, delta)
		if node.has_meta(&"trail"):
			_stretch_trail(node.get_meta(&"trail") as CPUParticles3D, 0.0 if fresh else was.distance_to(node.global_position))
		node.visible = f.spawn.fuse_ticks > 0 or not _from_muzzle.has(f) or not _at_the_eye(node.global_position)

		# A rocket points where it is going; a grenade tumbles, which is what a thrown
		# object does and what tells a watcher it is not a rocket.
		if f.spawn.fuse_ticks <= 0 and f.velocity.length_squared() > 0.01:
			node.look_at(f.position + f.velocity, _up_for(f.velocity))
		elif not f.resting:
			node.rotate_x(0.2)

	# Every live round is drawn, so the drawn ones match the live ones unless some landed: only then find which (no
	# per-frame set of the live ones).
	if _drawn.size() == live.size():
		return
	for f: FcProjectiles.Flying in _drawn.keys():
		if not live.has(f):
			_release(f)


## A round launched this frame starts at the shooter's muzzle (a thrown grenade, at the hand), not the eye the shot is simulated from.
## A fuse's light stays dark until the grenade has left the hand: lit at the eye it floods the whole view red.
# hot-script: runs once a new round, not a frame
func _note_muzzle_start(f: FcProjectiles.Flying) -> void:
	if not muzzle_of.is_valid():
		return
	var at: Variant = muzzle_of.call(f.spawn.owner_entity)
	if at is Vector3 and (at as Vector3).is_finite():
		var offset: Vector3 = (at as Vector3) - f.position
		if offset.length() < 3.0:
			var node := _drawn[f] as Node3D
			var light: Light3D = node.get_meta(&"fuse") if node.has_meta(&"fuse") else null
			if light != null:
				light.visible = false
			if _native:
				_views[f].call(&"ease", offset, MUZZLE_EASE, light)  # perf-lint: allow dynamic_call once a new round
			else:
				_from_muzzle[f] = [offset, 0.0, light]
			if (_drawn[f] as Node).has_meta(&"trail") and f.velocity.length_squared() > 0.01:
				launched.emit(at as Vector3, f.velocity.normalized(), f.spawn.id)


## Whether [param at] is within [constant NEAR_HIDE] of the camera that draws it.
func _at_the_eye(at: Vector3) -> bool:
	var camera := get_viewport().get_camera_3d()  # perf-lint: allow singleton_lookup only in a rocket's first 0.18 s
	return camera != null and camera.global_position.distance_squared_to(at) < NEAR_HIDE * NEAR_HIDE


## The launch offset of [param f] at this frame: all of it at launch, none after [constant MUZZLE_EASE].
func _muzzle_offset(f: FcProjectiles.Flying, delta: float) -> Vector3:
	var held: Variant = _from_muzzle.get(f)
	if held == null:
		return Vector3.ZERO
	var age: float = float(held[1]) + delta
	held[1] = age
	if age >= MUZZLE_EASE:
		if held[2] != null:
			(held[2] as Light3D).visible = true
		_from_muzzle.erase(f)
		return Vector3.ZERO
	return (held[0] as Vector3) * (1.0 - age / MUZZLE_EASE)


func drawn_count() -> int:
	return _drawn.size()


## Drops everything drawn: a map change, the client leaving.
func clear() -> void:
	for f in _drawn.keys():
		_release(f)
	_fade_landed(TRAIL_LIFETIME)


## Takes the drawn node of [param f] back for its weapon's next shot.
# hot-script: runs once a landed round, not a frame
func _release(f: Variant) -> void:
	var node := _drawn[f] as Node3D
	_drawn.erase(f)
	_from_muzzle.erase(f)
	_views.erase(f)
	if node.has_meta(&"trail"):
		_leave_trail(node)
	else:
		_park(node)


## A rocket that hit keeps its smoke for as long as a puff lives and loses the rest: the whole line vanished with the missile.
func _leave_trail(node: Node3D) -> void:
	var trail := node.get_meta(&"trail") as CPUParticles3D
	trail.emitting = false
	for part: Node in node.get_children():
		(part as Node3D).visible = part == trail
	_landed[node] = TRAIL_LIFETIME


## Takes back each landed rocket whose smoke is gone after [param delta] more seconds.
func _fade_landed(delta: float) -> void:
	for node: Node3D in _landed.keys():
		_landed[node] -= delta
		if _landed[node] > 0.0:
			continue
		_landed.erase(node)
		for part: Node in node.get_children():
			(part as Node3D).visible = true
		_park(node)


## Takes [param node] off the tree and keeps it for the next round of its weapon and kind.
func _park(node: Node3D) -> void:
	if node.has_meta(&"fuse"):
		(node.get_meta(&"fuse") as Light3D).visible = true
	remove_child(node)
	(_kinds(node.get_meta(&"id"))[int(node.get_meta(&"fused"))] as Array).append(node)


## [motor rounds, fused rounds] kept for [param weapon_id].
func _kinds(weapon_id: StringName) -> Array:  # perf-lint: allow untyped_array [motor, fused], once a new round
	var kinds: Variant = _spares.get(weapon_id)
	if kinds == null:
		kinds = [[], []]  # perf-lint: allow alloc once a weapon id
		_spares[weapon_id] = kinds
	return kinds


## A kept round of [param weapon_id] and kind, or a new one: the first of a kind builds its nodes (and compiled their pipelines).
func _take(weapon_id: StringName, fused: bool) -> Node3D:
	var spare: Array = _kinds(weapon_id)[int(fused)]  # perf-lint: allow untyped_array once a new round
	if spare.is_empty():
		return _make(weapon_id, fused)
	var node := spare.pop_back() as Node3D
	node.transform = Transform3D.IDENTITY
	node.visible = true
	return node


## Draws one of every rocket and thrown weapon [param metres] ahead of [param camera] for [param seconds] and keeps each for its
## weapon's first shot; returns how many. Real nodes in view compile the lit and fogged pipelines before the match, which a
## tiny-quad warm-up misses; otherwise the first rocket or grenade costs a long frame.
func warm_rounds(camera: Camera3D, metres: float, seconds: float) -> int:
	if camera == null or not is_inside_tree():
		return 0
	var made: Array[Node3D] = []
	var table: Dictionary = AwWeaponCatalogue.table()  # perf-lint: allow untyped_array the pack's own return type, once a load
	for id: StringName in table:
		var def := table[id] as GSWeaponDef
		var fused := def != null and def.tags.has(&"thrown")
		if fused or _has_missile(id):
			made.append(_take(id, fused))
	var cam := camera.global_transform
	var gap := 0.4
	for i in made.size():
		add_child(made[i])
		var across := (float(i) - float(made.size() - 1) * 0.5) * gap
		made[i].global_position = cam.origin - cam.basis.z * metres + cam.basis.x * across
	get_tree().create_timer(seconds).timeout.connect(_park_warmed.bind(made))
	return made.size()


func _park_warmed(made: Array[Node3D]) -> void:
	for node in made:
		if is_instance_valid(node) and node.get_parent() == self:
			_park(node)


func _make(weapon_id: StringName, fused: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "Projectile"
	root.set_meta(&"id", weapon_id)
	root.set_meta(&"fused", fused)

	# A launcher's own missile (fc-weapons level 27), nose along the flight: the shot reads as the weapon fired it.
	var missile := _missile(weapon_id)
	if missile != null:
		root.add_child(missile)
		var motor := not fused and _is_rocket(weapon_id)
		if motor:
			_add_motor(root, weapon_id)
		else:
			root.add_child(_fuse_light(root))
		return root

	var art: Variant = AwWeaponArtTable.table().get(weapon_id)

	if fused and art is AwWeaponVisual and (art as AwWeaponVisual).has_model():
		var model := AwModelCache.instantiate((art as AwWeaponVisual).model_path)

		if model != null:
			# The hand's turn and scale, without the hand's offset: the origin is the
			# grenade's own, and the entry's position is where it is.
			var placed := (art as AwWeaponVisual).world_transform()
			placed.origin = Vector3.ZERO
			model.transform = placed
			root.add_child(model)
			root.add_child(_fuse_light(root))
			return root

	root.add_child(_round())
	return root


## The glow, smoke and flame at a rocket's nozzle. A smaller rocket's nozzle is nearer its middle, so the offsets follow
## its scale: the quad launcher's flame hung clear of its tail.
func _add_motor(root: Node3D, weapon_id: StringName) -> void:
	var light := _exhaust_light()
	var flame := _exhaust_flame()
	var scale_of := float(_round_row(weapon_id)[1])
	light.position *= scale_of
	flame.position *= scale_of
	var trail := _smoke_trail()
	root.add_child(light)
	root.add_child(trail)
	root.set_meta(&"trail", trail)
	root.add_child(flame)


## Whether [param weapon_id] has a missile of its own to draw (fc-weapons level 27).
func _has_missile(weapon_id: StringName) -> bool:
	if GSAddonApi.build_level("fc_weapons") < MISSILE_LEVEL:
		return false
	return _missile_art != null and not _missile_failed.has(weapon_id) and bool(_missile_art.call(&"has_missile", weapon_id))  # perf-lint: allow dynamic_call once a new round; by path, FC's floor is below 27


## Whether [param weapon_id] fires a rocket, with a motor to burn and smoke; a grenade launcher's round is a thrown shell.
func _is_rocket(weapon_id: StringName) -> bool:
	return _round_row(weapon_id)[0] == &"rocket"


## [reload part, scale] of [param weapon_id]'s missile in `AwMissileArt.ROUNDS`; no part and 1.0 without a row.
func _round_row(weapon_id: StringName) -> Array:  # perf-lint: allow untyped_array the pack's row, once a new round
	var rounds: Dictionary = _missile_art.get_script_constant_map().get(&"ROUNDS", {})  # perf-lint: allow all once a new round, then pooled
	return rounds.get(weapon_id, [&"", 1.0])  # perf-lint: allow alloc once a new round


## fc-weapons' `AwMissileArt` model for [param weapon_id], or null: below level 27, for a weapon without a
## missile of its own, or when its model is not loaded. Reached by path; FC's floor is below 27.
func _missile(weapon_id: StringName) -> Node3D:
	if not _has_missile(weapon_id):
		return null
	var built: Variant = _missile_art.call(&"build", weapon_id)
	if built is Node3D:
		return built as Node3D
	_missile_failed[weapon_id] = true
	return null


## The motor's glow behind a flying missile: the hot round's light, moved to its tail.
func _exhaust_light() -> OmniLight3D:
	var light := OmniLight3D.new()
	light.name = "Exhaust"
	light.light_color = ROUND_COLOUR
	light.light_energy = 1.6
	light.light_cull_mask = WORLD_LIGHT_MASK
	light.omni_range = 4.0
	light.position = Vector3(0.0, 0.0, FLAME_BACK)
	light.shadow_enabled = false
	return light


## The motor's flame: an unshaded glow at the tail, white-hot in the middle and clear at the rim, so a rocket seen from
## behind is a flame and not the flat black disc of its dark nozzle, nor a flat orange one (launcher D1 in the real-match audit).
func _exhaust_flame() -> MeshInstance3D:
	_motor_assets()
	var flame := MeshInstance3D.new()
	flame.name = "Flame"
	flame.mesh = _flame_mesh
	flame.position = Vector3(0.0, 0.0, FLAME_BACK)
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return flame


## A rocket's smoke trail: grey puffs left in the world behind the motor, so a missile at forty metres is a
## line of smoke and not a hair-thin dart (launcher D4 in the real-match audit).
func _smoke_trail() -> CPUParticles3D:
	var trail := CPUParticles3D.new()
	trail.name = "Trail"
	trail.amount = TRAIL_AMOUNT
	trail.lifetime = TRAIL_LIFETIME
	trail.local_coords = false
	trail.position = Vector3(0.0, 0.0, FLAME_BACK + TRAIL_SPREAD)
	trail.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	trail.emission_box_extents = Vector3(0.02, 0.02, TRAIL_SPREAD)
	trail.angle_min = -180.0
	trail.angle_max = 180.0
	trail.direction = Vector3(0.0, 0.0, 1.0)
	trail.spread = 12.0
	trail.initial_velocity_min = 0.2
	trail.initial_velocity_max = 0.6
	trail.gravity = Vector3(0.0, 0.25, 0.0)
	trail.scale_amount_min = 0.7
	trail.scale_amount_max = 1.0
	_motor_assets()
	trail.scale_amount_curve = _trail_grow
	trail.color_ramp = _trail_fade
	trail.mesh = _trail_mesh
	return trail


## Puffs are born where the rocket stands this frame: the box covers the [param step] metres it moved since the last one, or a slow
## frame leaves a clump of smoke and a gap instead of a line.
func _stretch_trail(trail: CPUParticles3D, step: float) -> void:
	var half := maxf(TRAIL_SPREAD, step * 0.5)
	if absf(trail.emission_box_extents.z - half) < 0.02:
		return
	trail.emission_box_extents = Vector3(0.02, 0.02, half)
	trail.position.z = FLAME_BACK + half


## The flame and the trail's puff, curve and fade: built on the first rocket, shared by every one after it (each rocket
## built its own material and a 64x64 texture, a new pipeline per shot).
func _motor_assets() -> void:
	if _flame_mesh != null:
		return
	_flame_mesh = QuadMesh.new()
	_flame_mesh.size = Vector2.ONE * FLAME_RADIUS * 2.0
	var flame := StandardMaterial3D.new()
	flame.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	flame.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flame.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	flame.albedo_texture = _flame_texture()
	_flame_mesh.material = flame
	_trail_grow = Curve.new()
	_trail_grow.add_point(Vector2(0.0, 0.25))
	_trail_grow.add_point(Vector2(1.0, 1.0))
	_trail_fade = Gradient.new()
	# Clear at birth (a puff born at the muzzle must not sit in the shooter's face), grey in the middle, clear at the end.
	_trail_fade.set_color(0, Color(0.85, 0.85, 0.85, 0.0))
	_trail_fade.set_color(1, Color(0.6, 0.6, 0.6, 0.0))
	_trail_fade.add_point(0.06, Color(0.85, 0.85, 0.85, 0.45))
	_trail_mesh = QuadMesh.new()
	_trail_mesh.size = Vector2(TRAIL_PUFF, TRAIL_PUFF)
	var puff := StandardMaterial3D.new()
	puff.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	puff.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	# Without it a puff not born yet (zero scale, black) is drawn full size at the motor: a black ball on every rocket.
	puff.billboard_keep_scale = true
	puff.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	puff.distance_fade_min_distance = 0.8
	puff.distance_fade_max_distance = 3.0
	puff.vertex_color_use_as_albedo = true
	puff.albedo_texture = PUFF_TEXTURE
	_trail_mesh.material = puff


## The motor's flame: near white at the core, orange around it, clear at the rim.
static func _flame_texture() -> GradientTexture2D:
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.96, 0.8, 1.0))
	ramp.set_color(1, Color(1.0, 0.3, 0.05, 0.0))
	ramp.add_point(0.3, Color(1.0, 0.8, 0.4, 1.0))
	ramp.add_point(0.6, Color(1.0, 0.5, 0.12, 0.6))
	return _radial(ramp)


static func _radial(ramp: Gradient) -> GradientTexture2D:
	var tex := GradientTexture2D.new()
	tex.gradient = ramp
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	return tex


## A lit fuse: a small red light on a grenade.
##
## [b]Because the grenade alone could not be seen.[/b] Rendered, a frag resting fourteen
## metres away was two or three brown pixels on a grey floor — the size it really is, and
## a grenade nobody can see is one nobody can get away from, which is the only decision a
## grenade exists to force. The light lands on the floor round it, which is what the eye
## finds.
func _fuse_light(owner_node: Node3D) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.name = "Fuse"
	light.light_color = FUSE_COLOUR
	# A small pool under the grenade: at 2.2 over 1.6 m a throw beside a wall painted the whole wall and floor red.
	light.light_energy = 0.45
	light.light_cull_mask = WORLD_LIGHT_MASK
	light.omni_range = 0.9
	light.position = Vector3(0.0, 0.15, 0.0)
	light.shadow_enabled = false
	owner_node.set_meta(&"fuse", light)
	return light


## The round's mesh and material, built now for a draw under the loading cover (GSLoadGate.warm_up): the first
## launcher shot compiled them, 34 ms and 4 pipelines on a GPU box.
func warm() -> Array:
	_round_assets()
	return [_round_mesh, _round_material]


## A small hot sphere with a light: a launcher's round, or anything without a model.
func _round() -> Node3D:
	_round_assets()
	var holder := Node3D.new()

	var mesh := MeshInstance3D.new()
	mesh.mesh = _round_mesh
	mesh.material_override = _round_material
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(mesh)

	var light := OmniLight3D.new()
	light.light_color = ROUND_COLOUR
	light.light_energy = 1.6
	light.light_cull_mask = WORLD_LIGHT_MASK
	light.omni_range = 4.0
	holder.add_child(light)

	return holder


func _round_assets() -> void:
	if _round_mesh != null:
		return
	_round_mesh = SphereMesh.new()
	_round_mesh.radius = ROUND_RADIUS
	_round_mesh.height = ROUND_RADIUS * 2.0
	_round_material = StandardMaterial3D.new()
	_round_material.albedo_color = ROUND_COLOUR
	_round_material.emission_enabled = true
	_round_material.emission = ROUND_COLOUR
	_round_material.emission_energy_multiplier = 3.0
	_round_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


static func _up_for(direction: Vector3) -> Vector3:
	return Vector3.RIGHT if absf(direction.normalized().dot(Vector3.UP)) > 0.99 else Vector3.UP
