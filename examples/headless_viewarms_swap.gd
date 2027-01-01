extends GSGameCheckSuite
## Swapping weapons never grows the first-person arms: every slot of a real loadout (the knife, a pocket pistol, a machine gun, a launcher, the
## thrown) is drawn by its key over and over, in order, at random, mid-draw, mid-reload, reloaded walking into a wall and after a respawn, and after
## each settled swap the hands, forearms and arms measure what they did the first time that weapon was drawn, life size.

const FcPresentation := preload("../game/fc_presentation.gd")

## The loadouts every slot is filled with, one after the other (the machine gun and the launcher share a slot): the
## pocket pistol filled the screen with a glove in a real match.
const LOADOUTS: Array = [[&"knife", &"derringer", &"lmg", &"frag"], [&"knife", &"pistol", &"launcher", &"frag"]]
## Random swaps after the ordered rounds (seeded: a failure replays).
const RANDOM_SWAPS := 24
const ORDERED_ROUNDS := 3
const SEED := 20261202
## Relative drift any measure may show against that weapon's first settled draw: the idle clip bends the elbow 3%,
## a compounding growth passes 5% within a few draws.
const DRIFT := 0.05
## A drawn hand bigger than this many times life size fills the screen.
const HAND_MAX := 2.0
## Nearest the wrist may sit to the eye (metres); the arms keep it 0.1 m off.
const WRIST_NEAR_M := 0.06
## Farthest the wrist may sit from the eye (metres): further is no longer the player's own arm.
const WRIST_FAR_M := 1.2
## Most of the view's height a drawn hand may span (its size over its distance, times the lens): a life-size hand at
## the grip spans about a quarter; one filling the screen, well over 1.
const HAND_SPAN_MAX := 0.8
## At a wall fc-weapons pushes the gun, with its support hand, toward the eye (nightly fcw-keep-distance-support-hand-1):
## there a hand may span up to the whole view, never more (it spanned 2.5 before the arms held it off).
const HAND_SPAN_WALL_MAX := 1.0
## Down the sights the grip hand comes to the eye on purpose (aimed_hand_min_depth 0.1) and the lens is the gun's zoom, so the
## span (a hand node's size over its distance, not its drawn area) reads 1.0 for a rifle whose drawn glove is a quarter of the
## screen (anim_review ads). The bound is the same one view as at a wall.
const HAND_SPAN_AIMED_MAX := 1.2
## Seconds a swap is given to settle (the forearm eases at FORE_RATE, under a second end to end).
const SETTLE_S := 1.6
## An elbow pole still slewing faster than this (per frame) is a rig still moving: a held two-hand gun's settles under 0.003.
const POLE_REST := 0.005
## Seconds the elbows are given to come to rest after the settle (the first rifle draw's support elbow is still turning at 1.6 s).
const POLE_REST_BY_S := 4.0
## Seconds the view model is given to draw the held weapon (a first draw waits on its staged, asynchronous mount).
const DRAWN_BY_S := 20.0

var _client: Node = null
var _scratch_dir := ""
var _first: Dictionary = {}
var _swaps := 0
var _sections := 0
var _finished := 0
## Over the swap so far: the nearest a drawn hand or forearm joint came to the eye (m), the most of the view a hand spanned.
var _near := INF
var _big := 0.0
## Which hand spanned the most of the view, how far off it was and what it was doing.
var _big_at := ""
## Over the swap so far, every drawn mesh of the arms and the view model nearer the eye than MESH_NEAR_M: path -> nearest (m).
var _close := {}
const MESH_NEAR_M := 0.08
## Runs [method _sample_drawn] after every other node's _process: at process_frame the physics step has already moved the
## camera under the gun, while the arms only follow it in their own _process, so a hand read there is not where it is drawn.
var _tail := FrameTail.new()


## Calls [member read] at the end of a frame it was asked for.
class FrameTail extends Node:
	var read := Callable()
	var wanted := false

	func _init() -> void:
		process_priority = 1 << 30

	func _process(_delta: float) -> void:
		if wanted:
			wanted = false
			read.call()


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_scratch_dir = FcPresentation.use_scratch_settings("headless_viewarms_swap")
	_client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	_client.set("force_offline", true)
	_client.set("mouse_capture_override", true)
	add_child(_client)
	_tail.read = _sample_drawn
	add_child(_tail)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: swapping weapons keeps the first-person arms life size")
	if not await _until(func() -> bool: return _client.get("player") != null and _client.get("view_arms") != null, 30.0):
		_check(false, "the offline client arms its player")
		_end()
		return
	if not await _until(func() -> bool: return bool(_client.call(&"is_ready_to_show")), 60.0):
		_check(false, "the loading cover lifts")
		_end()
		return
	var me = _client.get("player")
	# The round's countdown holds the arsenal and then hands out its own loadout: ours goes in after.
	if not await _until(func() -> bool: return not me.arsenal.disabled, 30.0):
		_check(false, "the round goes live")
		_end()
		return
	# The round's own loadout is fetched asynchronously after the countdown: ours goes in once it has.
	var _round_kit := await _until(func() -> bool: return me.arsenal.current() != null and me.arsenal.slots().size() > 1, 30.0)
	await _seconds(1.0)
	me.health.invulnerable = true
	for loadout: Array in LOADOUTS:
		await _cycle(me, loadout)
	_check(_swaps >= 20, "at least 20 settled swaps (%d)" % _swaps)
	_end()


## Every swap of [method _run] with [param loadout] in the hands.
func _cycle(me: Node, loadout: Array) -> void:
	_arm_loadout(me, loadout)
	var slots: Array[int] = []
	for id: StringName in loadout:
		slots.append(int(me.arsenal.catalogue.get_def(id).slot))
	var tag := " (%s)" % loadout[2]
	_section("in slot order" + tag)
	for _round in ORDERED_ROUNDS:
		for slot in slots:
			await _swap(me, slot)
	_section("at random" + tag)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	for _i in RANDOM_SWAPS:
		await _swap(me, slots[rng.randi_range(0, slots.size() - 1)])
	_section("mid-draw" + tag)
	for slot in slots:
		var next: int = slots[(slots.find(slot) + 1) % slots.size()]
		await _equip(me, next)
		# Interrupted at a state, not after a frame count: four frames on a loaded box were a later point of the draw.
		await _until(func() -> bool: return _drawing(me, next), 3.0)
		await _swap(me, slot)
	_section("mid-reload" + tag)
	for slot in [slots[1], slots[2]]:
		await _swap(me, slot)
		_press(&"arena_fire", true)
		await _seconds(0.3)
		_press(&"arena_fire", false)
		_press(&"arena_reload", true)
		var began := await _until(func() -> bool: return me.arsenal.is_reloading(), 3.0)
		_press(&"arena_reload", false)
		print("  slot %d reloading: %s" % [slot, began])
		await _seconds(0.2)
		await _swap(me, slots[(slots.find(slot) + 1) % slots.size()])
		await _swap(me, slot)
	_section("whole reload" + tag)
	for slot in [slots[1], slots[2]]:
		await _swap(me, slot)
		_press(&"arena_fire", true)
		await _seconds(0.3)
		_press(&"arena_fire", false)
		_press(&"arena_reload", true)
		var _began := await _until(func() -> bool: return me.arsenal.is_reloading(), 3.0)
		_press(&"arena_reload", false)
		_near = INF
		_big = 0.0
		_close.clear()
		while me.arsenal.is_reloading():
			_sample()
			await get_tree().process_frame
		var id: StringName = me.arsenal.current().def.id
		print("  %s reload: nearest hand %.3f m, widest hand %.2f of the view" % [id, _near, _big])
		_check(_near > WRIST_NEAR_M, "%s reload: no hand comes nearer the eye than %.2f m (%.3f)" % [id, WRIST_NEAR_M, _near])
		_check(_close.is_empty(), "%s reload: no drawn mesh comes nearer the eye than %.2f m" % [id, MESH_NEAR_M], str(_close))
		_check(_big < HAND_SPAN_MAX, "%s reload: no hand spans more than %.2f of the view (%.2f)" % [id, HAND_SPAN_MAX, _big])
	_section("aimed" + tag)
	# Down the sights a pocket pistol's grip comes up under the eye: a real match filled the screen with its glove.
	_press(&"arena_aim", true)
	for _round in 2:
		for slot in slots:
			await _swap(me, slot)
	_press(&"arena_aim", false)
	await _seconds(0.5)
	_section("reload walking into a wall" + tag)
	var home: Transform3D = me.global_transform
	var facing := _facing_a_wall(home)
	for slot in [slots[1], slots[2]]:
		me.spawn(facing, 0)
		await _reload_at_wall(me, loadout, slot)
		me.spawn(home, 0)  # off the wall: its pull would rescale every later draw
	_section("respawn" + tag)
	for _i in 2:
		me.spawn(home, 0)
		_arm_loadout(me, loadout)
		for slot in slots:
			await _swap(me, slot)
	_finished += 8


func _arm_loadout(me: Node, loadout: Array) -> void:
	me.arsenal.clear()
	for id: StringName in loadout:
		var given: GSResult = me.arsenal.give(id)
		_check(given.ok, "%s is given" % id, str(given) if not given.ok else "")
	var held: Array[String] = []
	for slot: int in me.arsenal.slots():
		held.append("%d %s" % [slot, me.arsenal.slot_at(slot).id()])
	print("  loadout: %s" % ", ".join(held))


## Switches to [param slot] the way a slot key's request ends up (holster, then draw), and gives it four frames:
## the gun is still coming up after them.
func _equip(me: Node, slot: int) -> void:
	me.arsenal.equip(slot)
	await _frames(4)


func _press(action: StringName, down: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = down
	Input.parse_input_event(event)


func _section(what: String) -> void:
	_sections += 1
	print("")
	print(what)


## [param at], turned square to the nearest wall around it: which way a spawn faces, and what stands there, is the default map's.
func _facing_a_wall(at: Transform3D) -> Transform3D:
	var from := at.origin + Vector3.UP * 0.9
	var space := get_viewport().world_3d.direct_space_state
	var nearest := 60.0
	var into := Vector3.ZERO
	for i in 48:
		var ray := PhysicsRayQueryParameters3D.create(from, from + Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 48.0) * 60.0)
		var hit := space.intersect_ray(ray)
		if hit.is_empty() or not hit.collider is StaticBody3D or absf(hit.normal.y) > 0.3:
			continue
		if from.distance_to(hit.position) < nearest:
			nearest = from.distance_to(hit.position)
			into = -Vector3(hit.normal.x, 0.0, hit.normal.z).normalized()
	_check(into != Vector3.ZERO, "a wall stands near the spawn")
	print("  the wall is %.1f m off" % nearest)
	return Transform3D(Basis.looking_at(into) if into != Vector3.ZERO else at.basis, at.origin)


## Walks into a wall firing [param slot] dry and reloading, as real_match's driver does: the wall's push tipped a
## derringer's breech to the eye and drew the loading glove 1.2 views wide (real_match).
func _reload_at_wall(me: Node, loadout: Array, slot: int) -> void:
	_arm_loadout(me, loadout)  # the round's kit can arrive after ours and replace it
	await _swap(me, slot)
	var want: StringName = &""
	for id: StringName in loadout:
		want = id if int(me.arsenal.catalogue.get_def(id).slot) == slot else want
	_check(me.arsenal.current().def.id == want, "%s is held at the wall (%s)" % [want, me.arsenal.current().def.id])
	var vm: Node = _client.get("view_model")
	_near = INF
	_big = 0.0
	_close.clear()
	var pushed := 0.0
	var reloads := 0
	var was := false
	_press(&"gs_fps_forward", true)
	var began := Time.get_ticks_msec()
	var i := 0
	# At least 12 s, and until the magazine has run dry and been changed: the trigger is pulled by frames, so a slow box fires slower.
	while Time.get_ticks_msec() < began + 12000 or ((reloads == 0 or was) and Time.get_ticks_msec() < began + 60000):
		_press(&"arena_fire", (i / 15) % 3 != 2)
		i += 1
		_sample()
		var wall = vm.get(&"_wall") if vm != null else null
		pushed = maxf(pushed, float(wall.get(&"amount")) if wall != null else 0.0)
		var now: bool = me.arsenal.is_reloading()
		reloads += 1 if now and not was else 0
		was = now
		await get_tree().process_frame
	_press(&"arena_fire", false)
	_press(&"gs_fps_forward", false)
	var id: StringName = me.arsenal.current().def.id
	print("  %s at a wall: %d reloads, wall push %.2f, nearest hand %.3f m, widest hand %.2f of the view (%s), %d frames" % [id, reloads, pushed, _near, _big, _big_at, i])
	_check(reloads > 0 and pushed > 0.0, "%s reloads against a wall (%d reloads, push %.2f)" % [id, reloads, pushed])
	_check(_near > WRIST_NEAR_M, "%s at a wall: no hand comes nearer the eye than %.2f m (%.3f)" % [id, WRIST_NEAR_M, _near])
	_check(_big < HAND_SPAN_WALL_MAX, "%s at a wall: no hand spans more than %.2f of the view (%.2f)" % [id, HAND_SPAN_WALL_MAX, _big], _big_at)
	# The gun and its reload props are fc-weapons' (its world pull stops at life size): reported, not judged here.
	if _big >= HAND_SPAN_MAX or not _close.is_empty():
		print("  NOTE  %s at a wall: widest hand %.2f, meshes nearer than %.2f m %s (nightly fcw-keep-distance-support-hand-1)" % [id, _big, MESH_NEAR_M, str(_close)])


## Equips [param slot], waits for it to settle and holds every measure to that weapon's first.
func _swap(me: Node, slot: int) -> void:
	await _equip(me, slot)
	_near = INF
	_big = 0.0
	_close.clear()
	var held := await _until(func() -> bool: _sample(); return me.arsenal.current() != null and int(me.arsenal.current().def.slot) == slot and not me.arsenal.is_switching(), 3.0)
	if not held:
		var cur = me.arsenal.current()
		_check(false, "slot %d comes up" % slot, "holding %s, switching %s, slots %s" % [cur.id() if cur != null else &"-", me.arsenal.is_switching(), me.arsenal.slots()])
		return
	# The arsenal holds it before the view model draws it: the first draw of a gun is staged (its art and arms mount
	# asynchronously, 1.5 s alone, longer on a loaded box) and keeps the last gun until then, so the settle clock
	# starts once the held gun is drawn.
	var drawn := await _until(func() -> bool: _sample(); return _draws_held(me), DRAWN_BY_S)
	if not drawn:
		_check(false, "slot %d is drawn by the view model" % slot, "view model %s, holding %s" % [_view_model_id(), me.arsenal.current().def.id])
		return
	var settle := Time.get_ticks_msec() + int(SETTLE_S * 1000.0)
	while Time.get_ticks_msec() < settle:
		_sample()
		await get_tree().process_frame
	# A bolt or pump cycling when the clock runs out pinches the support hand (0.73 vs 0.83): measure the gun at rest.
	var vm_rest: Node = _client.get("view_model")
	var rest_by := Time.get_ticks_msec() + 3000
	while vm_rest != null and float(vm_rest.get(&"_cycle_t")) >= 0.0 and Time.get_ticks_msec() < rest_by:
		_sample()
		await get_tree().process_frame
	# A reload interrupted by an earlier swap resumes on the draw and moves the arms: measure once it has finished.
	var reload_by := Time.get_ticks_msec() + 6000
	while me.arsenal.is_reloading() and Time.get_ticks_msec() < reload_by:
		_sample()
		await get_tree().process_frame
	# The first draw of a two-hand gun brings the support elbow over from the last grip a few degrees a frame (pole speed 0.023 and a 2.5 degree turn
	# still unwinding at 1.6 s): its upper arm then reads 0.211 against 0.215..0.224 at rest, which was the rifle's 2026-12 drift flake. Measure once
	# both elbows have stopped and the arms hold the drawn gun's grip with the free arm folded to it.
	var rest_poles_by := Time.get_ticks_msec() + int(POLE_REST_BY_S * 1000.0)
	while not _elbows_at_rest() and Time.get_ticks_msec() < rest_poles_by:
		_sample()
		await get_tree().process_frame
	# Never measure a moving rig: a drift then names the timing, not the arms (the 2026-12 flake).
	if me.arsenal.is_reloading() or not _draws_held(me) or not _elbows_at_rest():
		_check(false, "slot %d is drawn and still before the measure" % slot, "reloading %s, view model %s, elbows %s" % [me.arsenal.is_reloading(), _view_model_id(), _elbow_state()])
		return
	_swaps += 1
	var id: StringName = me.arsenal.current().def.id
	var now := _measure()
	if now.is_empty():
		return
	var key := String(id) + (" aimed" if Input.is_action_pressed(&"arena_aim") else "")
	if not _first.has(key):
		_first[key] = now
		print("  %s first: %s" % [id, _fmt(now)])
	var first: Dictionary = _first[key]
	print("  swap %d %s (%s): nearest hand %.3f m, widest hand %.2f of the view, wrist %.3f m" % [_swaps, key, _client.view_arms.get(&"_pose"), _near, _big, float(now.get("wrist_eye", -1.0))])
	var drift := ""
	for k: String in now:
		if not first.has(k):
			continue  # a mesh rebuilt on each draw (a belt's links, a magazine) has a new name
		var a := float(first[k])
		var b := float(now[k])
		if absf(b - a) > DRIFT * maxf(absf(a), 0.01):
			drift += " %s %.4f->%.4f" % [k, a, b]
	if drift != "":
		drift += " (reloading %s, ammo %s, cycle %s)" % [me.arsenal.is_reloading(), me.arsenal.current().get(&"ammo"), vm_rest.get(&"_cycle_t") if vm_rest != null else -1]
	# Down the sights the lens eases from the last weapon's zoom, so an aimed draw is held to the bounds below only.
	if not key.ends_with(" aimed"):
		_check(drift == "", "swap %d to %s measures as its first draw" % [_swaps, id], drift)
	var hand := float(now.get("hand_x_life", 0.0))
	_check(hand > 0.0 and hand < HAND_MAX, "swap %d to %s: the hand is life size (%.2fx)" % [_swaps, id, hand])
	_check(_near > WRIST_NEAR_M, "swap %d to %s: no hand or forearm joint comes nearer the eye than %.2f m on the way (%.3f)" % [_swaps, id, WRIST_NEAR_M, _near])
	var span_max := HAND_SPAN_AIMED_MAX if key.ends_with(" aimed") else HAND_SPAN_MAX
	_check(_big < span_max, "swap %d to %s: no hand spans more than %.2f of the view on the way (%.2f)" % [_swaps, id, span_max, _big])
	_check(_close.is_empty(), "swap %d to %s: no drawn mesh comes nearer the eye than %.2f m" % [_swaps, id, MESH_NEAR_M], str(_close))
	if now.has("wrist_eye"):
		var d := float(now.wrist_eye)
		_check(d > WRIST_NEAR_M and d < WRIST_FAR_M, "swap %d to %s: the wrist sits %.3f m from the eye" % [_swaps, id, d])


## Every size the arms draw at, world: the held node, the figure, the forearm ease, the real hand, the arm bones' lengths.
func _measure() -> Dictionary:
	var va: Node = _client.get("view_arms")
	var arms: GSPlayerViewArms = va.get("arms")
	var camera: Camera3D = _client.get("player").camera
	if arms == null or arms.arms() == null:
		return {}
	var out := {}
	out["node"] = arms.global_transform.basis.get_scale().y
	out["figure"] = arms.arms().global_transform.basis.get_scale().y
	out["fore"] = float(arms.get(&"_fore"))
	out["hand_world"] = (arms.hand_life_size() * arms.global_transform.basis.get_scale().y)
	out["depth"] = float(va.get(&"_depth"))
	var life := arms.held_scale * arms.hand_size * arms.hand_scale / 0.5
	out["hand_x_life"] = (arms.hand_life_size() * arms.global_transform.basis.get_scale().y) / maxf(life, 0.0001)
	var hands := arms.hands()
	if hands.size() == 2 and hands[0].visible:
		out["real_hand"] = hands[0].global_transform.basis.get_scale().y
	var vm: Node = _client.get("view_model")
	var frame: Node3D = vm.get(&"_hands_frame") if vm != null else null
	if frame != null:
		out["hands_frame"] = frame.global_transform.basis.get_scale().y
	for mi in _drawn():
		out["scale " + _name(mi)] = mi.global_transform.basis.get_scale().y
	var sk := arms.arms().find_children("*", "Skeleton3D", true, false)
	if not sk.is_empty():
		var bones := _arm_bones(sk[0] as Skeleton3D, camera)
		for k: String in bones:
			out[k] = bones[k]
	return out


## The drawn right arm's lengths and the wrist's distance from the eye, by the rig's bone names (UpperArm.R...).
func _arm_bones(sk: Skeleton3D, camera: Camera3D) -> Dictionary:
	var at := func(prefix: String) -> Vector3:
		for i in sk.get_bone_count():
			var n := sk.get_bone_name(i)
			if n.begins_with(prefix) and (n.ends_with("R") or n.ends_with("r")):
				return sk.global_transform * sk.get_bone_global_pose(i).origin
		return Vector3.INF
	var upper: Vector3 = at.call("UpperArm")
	var lower: Vector3 = at.call("LowerArm")
	var wrist: Vector3 = at.call("Middle1")
	if not (upper.is_finite() and lower.is_finite() and wrist.is_finite()):
		return {}
	return {"upper_len": upper.distance_to(lower), "fore_len": lower.distance_to(wrist), "wrist_eye": wrist.distance_to(camera.global_position)}


## Asks for this frame's drawn hands to be read once every node has posed.
func _sample() -> void:
	_tail.wanted = true


## Every frame of a swap: the drawn hands' and forearm joints' nearest distance to the eye, the biggest share of the view a hand spans.
func _sample_drawn() -> void:
	var va: Node = _client.get("view_arms")
	var arms: GSPlayerViewArms = va.get("arms") if va != null else null
	var camera: Camera3D = _client.get("player").camera
	if arms == null or arms.arms() == null or not arms.is_visible_in_tree() or camera == null:
		return
	var eye := camera.global_position
	for mi in _drawn():
		if mi.skin != null:
			continue
		var local := mi.global_transform.affine_inverse() * eye
		var box := mi.get_aabb()
		var d := (mi.global_transform * local.clamp(box.position, box.end)).distance_to(eye)
		if d < MESH_NEAR_M:
			var key := _name(mi)
			_close[key] = minf(float(_close.get(key, INF)), snappedf(d, 0.001))
	var k := arms.lens()
	var size := (arms.hand_life_size() * arms.global_transform.basis.get_scale().y)
	for hand in arms.hands():
		if hand.is_visible_in_tree():
			var d := hand.global_position.distance_to(eye)
			_near = minf(_near, d)
			var span := k * size * 0.2 / maxf(d, 0.001)
			if span > _big:
				_big = span
				_big_at = "%s %.3f m off, hand %.2f, reloading %s" % [hand.name, d, size, _client.get("player").arsenal.is_reloading()]
	var sk := arms.arms().find_children("*", "Skeleton3D", true, false)
	if sk.is_empty():
		return
	var skel := sk[0] as Skeleton3D
	for bone in ["LowerArm.R", "LowerArm.L", "Middle1.R", "Middle1.L"]:
		var i := skel.find_bone(bone)
		var s := skel.get_bone_global_pose(i).basis.get_scale().y if i >= 0 else 0.0
		if i >= 0 and s > 0.01:
			_near = minf(_near, (skel.global_transform * skel.get_bone_global_pose(i).origin).distance_to(eye))


## Every visible mesh of the arms and the view model (the gun, its props, AwViewArms if it is drawn).
func _drawn() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for root: Node in [_client.get("view_arms"), _client.get("view_model")]:
		if root == null or not (root as Node3D).is_visible_in_tree():
			continue
		for n in root.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi.mesh != null and mi.is_visible_in_tree():
				out.append(mi)
	return out


func _name(mi: MeshInstance3D) -> String:
	var vm: Node = _client.get("view_model")
	var root: Node = vm if vm != null and vm.is_ancestor_of(mi) else _client.get("view_arms")
	return str(root.get_path_to(mi)) + ("" if mi.skin == null else "*")


func _fmt(m: Dictionary) -> String:
	var parts: Array[String] = []
	for k: String in m:
		parts.append("%s %.4f" % [k, float(m[k])])
	return ", ".join(parts)


func _end() -> void:
	var abs_dir := ProjectSettings.globalize_path(_scratch_dir)
	for f in DirAccess.get_files_at(abs_dir):
		var _gone := DirAccess.remove_absolute(abs_dir.path_join(f))
	var _removed := DirAccess.remove_absolute(abs_dir)
	_report_sections(_sections, _finished, 8 * LOADOUTS.size())


## The view model draws the held weapon: its own model, not the last gun kept while a late group streams.
func _draws_held(me: Node) -> bool:
	var vm: Node = _client.get("view_model")
	var cur = me.arsenal.current()
	return vm != null and cur != null and vm.get(&"_late_art") == null and _view_model_id() == cur.def.id


## The first-person arms (GSPlayerViewArms), or null.
func _arms() -> Object:
	var va: Node = _client.get("view_arms")
	return va.get(&"arms") if va != null else null


## Both elbow poles have stopped slewing (under [constant POLE_REST] a frame): the arms are at rest, not still turning over from the last grip.
func _elbows_at_rest() -> bool:
	var ar := _arms()
	if ar == null:
		return true
	if absf(float(ar.get(&"_pole_speed_right"))) >= POLE_REST or absf(float(ar.get(&"_pole_speed_left"))) >= POLE_REST:
		return false
	return _arms_hold_drawn(ar)


## The arms hold the drawn view model's own grip and the free arm has finished folding (or unfolding) to it: under load
## the first rifle draw after the fists was measured while the arms still held the fists' one-hand grip, the support
## hand folded to 0.006 of its size (the 2026-12 concurrent-run flake).
func _arms_hold_drawn(ar: Object) -> bool:
	var vm: Node = _client.get("view_model")
	var held: Variant = ar.get(&"_grip")
	if vm == null or held == null or held.anchor == null or held.anchor != vm.get(&"_hands_anchor"):
		return false
	return float(ar.get(&"_fold")) == (1.0 if ar.call(&"_left_hidden") else 0.0)


func _elbow_state() -> String:
	var ar := _arms()
	if ar == null:
		return "-"
	return "pole %.4f/%.4f turn %.2f/%.2f fold %.3f grip %s" % [float(ar.get(&"_pole_speed_right")), float(ar.get(&"_pole_speed_left")), float(ar.get(&"_turn_right")), float(ar.get(&"_turn_left")), float(ar.get(&"_fold")), _arms_hold_drawn(ar)]


## The weapon in [param slot] is coming up in the view model: drawn by it and part way out of the holster.
func _drawing(me: Node, slot: int) -> bool:
	var cur = me.arsenal.current()
	if cur == null or int(cur.def.slot) != slot or not _draws_held(me):
		return false
	var pose: Object = _client.get("view_model").get(&"_pose")
	return pose != null and float(pose.call(&"deploy_fraction")) > 0.0


func _view_model_id() -> StringName:
	var vm: Node = _client.get("view_model")
	return vm.call(&"equipped") if vm != null else &""


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _seconds(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await get_tree().process_frame
	return bool(condition.call())
