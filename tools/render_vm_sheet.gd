extends SceneTree

## The offline client's view model of every catalogue weapon with each attachment it takes: a hip, an ADS and a mid-reload frame
## per variant (bare, one per attachment, one with every mount filled), as <out>/<id>__<variant>__{hip,ads,reload}.png for
## tools/render_vm_sheet.sh. Prints the hands' distance from their grips per frame and any fitting the view did not draw.
##   xvfb-run -a godot --path . --resolution 1920x1080 --script tools/render_vm_sheet.gd [-- --only a,b --part 0/2 --bare]

const FcPresentation := preload("../game/fc_presentation.gd")
const FcAttach := preload("../game/fc_attach.gd")
const FcViewArms := preload("../game/fc_view_arms.gd")

const OUT_DIR := "screenshots/vmsheet"
const SIZE := Vector2i(960, 540)

var client: Node = null
var _problems := 0
var _frames := 0


func _initialize() -> void:
	preload("../game/fc_weapon_roles.gd").ensure()
	var _scratch := FcPresentation.use_scratch_settings("render_vm_sheet")
	client = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	client.set("mouse_capture_override", true)
	root.add_child(client)
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var args := OS.get_cmdline_user_args()
	await _wait(16.0)
	var gate: Variant = client.get("gate")
	for i in 240:
		if gate == null or (gate as Object).call(&"is_open"):
			break
		await _wait(0.5)
	await _wait_live()
	var ids: Array[String] = []
	for id: StringName in AwWeaponCatalogue.table():
		ids.append(String(id))
	ids.sort()
	var only := _arg(args, "--only", "")
	if only != "":
		ids.assign(Array(only.split(",")))
	var part := _arg(args, "--part", "0/1").split("/")
	for i in ids.size():
		if i % int(part[1]) == int(part[0]):
			await _weapon(StringName(ids[i]), args.has("--bare"))
	print("vmsheet: %d frames, %d problems" % [_frames, _problems])
	quit(0)


## A round going live hands the loadout back and cancels what is in hand.
func _wait_live() -> void:
	var game_obj: Object = client.get("game")
	var match_node: Object = game_obj.get("match_node") if game_obj != null else null
	for i in 600:
		if match_node == null or int(match_node.get("state")) == GSMatch.State.LIVE:
			break
		await _wait(0.5)
	await _wait(1.0)


## Variant name -> {mount: attachment id}.
func _variants(def: GSWeaponDef, bare_only: bool) -> Dictionary:
	var out := {"0bare": {}}
	if bare_only:
		return out
	var choices := FcAttach.catalogue().choices_for(def)
	var full := {}
	for mount: StringName in choices:
		var list: Array = choices[mount]
		for att: StringName in list:
			out["%s-%s" % [mount, att]] = {mount: att}
		if not list.is_empty():
			full[mount] = list[list.size() - 1]
	if full.size() > 1:
		out["zfull"] = full
	return out


func _weapon(id: StringName, bare_only: bool) -> void:
	var def: GSWeaponDef = AwWeaponCatalogue.table().get(id)
	if def == null:
		_problem("%s: not in the catalogue" % id)
		return
	var variants := _variants(def, bare_only)
	print("vmsheet %s: variants %s" % [id, ",".join(PackedStringArray(variants.keys()))])
	for variant: String in variants:
		for attempt in 3:
			if await _variant(id, variant, variants[variant]):
				break
			if attempt == 2:
				_problem("%s %s: never in hand" % [id, variant])


func _variant(id: StringName, variant: String, mounts: Dictionary) -> bool:
	var me: Variant = client.get("player")
	me.health.invulnerable = true
	if me.arsenal.carry != null:
		me.arsenal.carry.enabled = false
	var given: GSResult = me.arsenal.give(id)
	if not given.ok:
		_problem("%s: give failed: %s" % [id, given.message])
		return false
	var slot_index: int = (given.value as GSWeaponSlot).def.slot
	_bring_up(me.arsenal, slot_index)
	var fitting := GSWeaponFitting.make(id)
	for mount: StringName in mounts:
		fitting.fit(mount, mounts[mount])
	var fitted: GSResult = me.arsenal.fit(slot_index, fitting)
	if not fitted.ok:
		_problem("%s %s: fit failed: %s" % [id, variant, fitted.message])
		return true
	await _wait(1.6)
	var slot: GSWeaponSlot = me.arsenal.current()
	var view := _view_model(me)
	if slot == null or slot.def.id != id or view == null or view.equipped() != id:
		return false
	var key := str(view.call(&"_fitting_key"))
	if not mounts.is_empty() and key != fitting.key():
		_problem("%s %s: the view draws fitting '%s', not '%s'" % [id, variant, key, fitting.key()])
	var stem := "%s__%s" % [id, variant]
	await _shot(stem, "hip")
	Input.action_press(&"arena_aim")
	await _wait(0.3)
	for i in 40:
		if view.aim_fraction() >= 0.99:
			break
		await _wait(0.1)
	await _wait(0.4)
	await _shot(stem, "ads")
	Input.action_release(&"arena_aim")
	await _wait(0.6)
	if slot.def.uses_magazine():
		await _reload_frame(me, stem, slot, view)
	return true


func _reload_frame(me: Variant, stem: String, slot: GSWeaponSlot, view: AwViewModel) -> void:
	slot.magazine = clampi(1, 0, slot.def.magazine - 1)
	for _try in 6:
		Input.action_press(&"arena_reload")
		await _wait(0.15)
		Input.action_release(&"arena_reload")
		if me.arsenal.is_reloading():
			break
		await _wait(0.2)
	var deadline := Time.get_ticks_msec() + 12000
	var seen := 0.0
	while Time.get_ticks_msec() < deadline:
		seen = float(view.get(&"_reload_fraction"))
		if seen >= 0.45:
			break
		await process_frame
	if seen < 0.45:
		_problem("%s: the reload never reached half (%.2f, reloading %s)" % [stem, seen, me.arsenal.is_reloading()])
	await _shot(stem, "reload")
	# Switching away cancels it, so the next variant starts clean.
	var held: int = me.arsenal.current_slot()
	for other in range(1, me.arsenal.max_slots + 1):
		if other != held and me.arsenal.equip(other):
			break
	await _wait(0.2)


func _shot(stem: String, kind: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_viewport().get_texture().get_image()
	image.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_LANCZOS)
	var _saved := image.save_png("%s/%s__%s.png" % [OUT_DIR, stem, kind])
	_frames += 1
	print("vmframe %s %s hands %s" % [stem, kind, _hand_gaps()])


func _problem(line: String) -> void:
	_problems += 1
	print("vmproblem %s" % line)


func _view_model(me: Node) -> AwViewModel:
	var found := (me.camera as Node).find_children("*", "AwViewModel", true, false)
	return found[0] as AwViewModel if not found.is_empty() else null


## How far each drawn hand is from where the view model asked it to be, in metres.
func _hand_gaps() -> String:
	var mounts := client.find_children("ViewArms", "Node3D", true, false).filter(func(n: Node) -> bool: return n.get(&"_grip") != null)
	if mounts.is_empty():
		return "-"
	var grip: GSViewGrip = mounts[0].get(&"_grip")
	var figure := (mounts[0].get(&"arms") as GSPlayerViewArms).arms() as GSHumanoidFigure
	var skeleton := figure.skeleton() if figure != null else null
	if skeleton == null:
		return "-"
	var at := func(bone: String) -> Vector3: return skeleton.global_transform * skeleton.get_bone_global_pose(skeleton.find_bone(bone)).origin
	var right: float = (at.call("Middle1.R") as Vector3).distance_to(grip.grip_world())
	var left: float = (at.call("Middle1.L") as Vector3).distance_to(grip.support_world()) if grip.is_two_hand() else -1.0
	return "R %.2f L %.2f" % [right, left]


func _arg(args: PackedStringArray, key: String, fallback: String) -> String:
	var i := args.find(key)
	return args[i + 1] if i >= 0 and i + 1 < args.size() else fallback


func _wait(sec: float) -> void:
	await create_timer(sec, true, false, true).timeout


## Puts [param slot] in the hand at once; a weapon given into the slot already in hand needs a switch away first.
static func _bring_up(arsenal: GSWeaponArsenal, slot: int) -> void:
	if arsenal.current_slot() == slot:
		for other in range(1, arsenal.max_slots + 1):
			if other != slot and arsenal.equip(other):
				break
	var _equipped := arsenal.equip(slot)
