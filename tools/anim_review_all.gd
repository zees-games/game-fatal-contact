extends RefCounted
## The every-animation set of the animation review (tools/anim_review.gd --anims all, docs/anim-review.md): which clips a
## weapon has is read from its def and the attachment catalogue, so a new weapon is covered with no change here.

const FcAttach := preload("../game/fc_attach.gd")
const AttachmentPack := preload("res://addons/fc_weapons/content/aw_attachment_pack.gd")
const Modern := preload("res://addons/fc_weapons/modern/aw_modern.gd")
## What "all" stands for, before the per-weapon sight and attachment clips.
const BASE := ["idle", "walk", "sprint", "draw", "holster", "inspect", "ads", "single_fire", "auto_fire", "alt_fire",
	"bolt", "reload_empty", "reload_tactical", "melee", "throw"]
const SIGHT_MOUNTS := [&"optic", &"canted"]
## Mounts that are not drawn on the gun by design.
const UNDRAWN_MOUNTS := [&"ammo"]
## Clips in which the weapon or the hands must move.
const MOVING := ["walk", "sprint", "draw", "inspect", "ads", "fire", "single_fire", "auto_fire", "alt_fire", "bolt",
	"reload_empty", "reload_tactical", "melee", "throw"]
const MOVE_M := 0.003
const MOVE_DEG := 0.5


## [param anims] with "all" (or "sights", "fits") replaced by the clips weapon [param id] has.
static func expand(anims: PackedStringArray, id: StringName, def: GSWeaponDef) -> PackedStringArray:
	var out := PackedStringArray()
	for a in anims:
		match a:
			"all":
				out.append_array(PackedStringArray(BASE))
				out.append_array(_attachment_clips(def, true))
				out.append_array(_attachment_clips(def, false))
			"sights":
				out.append_array(_attachment_clips(def, true))
			"fits":
				out.append_array(_attachment_clips(def, false))
			_:
				out.append(a)
	return out


## "sight_<mount>_<id>_ads" per sight, or "fit_<mount>_<id>_idle" per other attachment the weapon takes.
static func _attachment_clips(def: GSWeaponDef, sights: bool) -> PackedStringArray:
	var out := PackedStringArray()
	var choices: Dictionary = FcAttach.catalogue().choices_for(def)
	for mount: StringName in choices:
		if SIGHT_MOUNTS.has(mount) != sights or UNDRAWN_MOUNTS.has(mount):
			continue
		for att: StringName in choices[mount]:
			out.append("%s_%s_%s_%s" % ["sight" if sights else "fit", mount, att, "ads" if sights else "idle"])
	return out


static func handles(a: String, def: GSWeaponDef) -> bool:
	if a in ["walk", "single_fire", "auto_fire", "alt_fire"] or a.begins_with("sight_") or a.begins_with("fit_"):
		return true
	return a == "throw" and _thrown(def)


static func _thrown(def: GSWeaponDef) -> bool:
	return AwWeaponIds.TAG_THROWN in def.tags or &"grenade" in def.tags or def.id == &"claymore"


## Plays clip [param a] on [param lab] (the anim review) through the game's own input and attachment paths.
static func clip(lab, a: String, me, id: StringName, def: GSWeaponDef, wdir: String) -> Dictionary:
	var res := {"status": "ok"}
	if a.begins_with("sight_") or a.begins_with("fit_"):
		return await _fitted(lab, a, me, id, def, wdir, res)
	if a != "walk" and a != "throw" and _thrown(def):
		return {"status": "n/a", "why": "thrown: covered by the throw clip"}
	await lab._ensure_in_hand(me, id, def)
	match a:
		"walk":
			await _walk(lab, me, wdir, res)
		"throw":
			var _given: GSResult = me.arsenal.give(id)
			await _held(lab, wdir, a, 90, &"arena_fire", 4, 24, res)
			await lab._wait(3.5)
		"single_fire":
			var was := _mode(me, def, GSWeaponDef.Fire.SEMI)
			await _held(lab, wdir, a, 45, &"arena_fire", 3, 6, res)
			_restore_mode(me, def, was)
		"auto_fire":
			if not def.allowed_fire_modes().has(GSWeaponDef.Fire.AUTO):
				return {"status": "n/a", "why": "no automatic fire mode"}
			var was := _mode(me, def, GSWeaponDef.Fire.AUTO)
			await _held(lab, wdir, a, 45, &"arena_fire", 3, 30, res)
			_restore_mode(me, def, was)
		"alt_fire":
			return await _alt_fire(lab, me, def, wdir, res)
	return res


## A clip of [param frames] (30 fps counts) with [param action] held from frame [param down] to [param up].
static func _held(lab, wdir: String, a: String, frames: int, action: StringName, down: int, up: int, res: Dictionary) -> void:
	await lab._clip(wdir, "fp_" + a, lab._f(frames), func(i: int) -> void:
		if i == lab._f(down):
			Input.action_press(action)
		elif i == lab._f(up):
			Input.action_release(action), res)
	Input.action_release(action)


static func _walk(lab, me, wdir: String, res: Dictionary) -> void:
	var start: Vector3 = me.controller.state.position
	var sampler: Object = lab.client.get("_sampler")
	var yaw_was := float(sampler.get(&"yaw")) if sampler != null else 0.0
	var pitch_was := float(sampler.get(&"pitch")) if sampler != null else 0.0
	var yaw: float = lab._clear_yaw(me, start, yaw_was) if sampler != null else 0.0
	if sampler != null:
		sampler.call(&"look_at_angles", yaw, pitch_was)
		await lab._wait(0.1)
	var keys: Array[StringName] = [&"gs_fps_forward", &"gs_fps_walk"]
	for k in keys:
		Input.action_press(k)
	await lab._wait(0.3)
	# The look sways left and right while walking, so the gun's sway shows as well as its bob.
	await lab._clip(wdir, "fp_walk", lab._f(72), func(i: int) -> void:
		if sampler != null:
			sampler.call(&"look_at_angles", yaw + 12.0 * sin(TAU * float(i) / float(lab._f(36))), pitch_was), res)
	for k in keys:
		Input.action_release(k)
	if (me.controller.state.position as Vector3).distance_to(start) < 0.5:
		res.merge({"status": "missing", "why": "the movement keys did not move the player"}, true)
	me.controller.state.position = start
	if sampler != null:
		sampler.call(&"look_at_angles", yaw_was, pitch_was)
	await lab._wait(0.6)


## Selects [param mode] when the gun has it; returns the mode index to put back.
static func _mode(me, def: GSWeaponDef, mode: GSWeaponDef.Fire) -> int:
	var was: int = me.arsenal.current().fire_mode_index
	if def.allowed_fire_modes().has(mode):
		var _set: bool = me.arsenal.set_fire_mode(mode)
	return was


static func _restore_mode(me, def: GSWeaponDef, index: int) -> void:
	var modes := def.allowed_fire_modes()
	if index >= 0 and index < modes.size():
		var _set: bool = me.arsenal.set_fire_mode(modes[index])


## The other fire: the fire-mode key on a selector gun; an under-barrel launcher or shotgun has no mechanic yet.
static func _alt_fire(lab, me, def: GSWeaponDef, wdir: String, res: Dictionary) -> Dictionary:
	if def.allowed_fire_modes().size() < 2:
		for mount_ids: Array in FcAttach.catalogue().choices_for(def).values():
			for att: StringName in mount_ids:
				if att == &"gl_m320" or att == &"masterkey":
					return {"status": "missing", "why": "%s fits but the game has no alternate fire" % att}
		return {"status": "n/a", "why": "one fire mode, no under-barrel weapon"}
	var was: int = me.arsenal.current().fire_mode_index
	var changed := [false]
	await lab._clip(wdir, "fp_alt_fire", lab._f(45), func(i: int) -> void:
		if i == lab._f(3):
			Input.action_press(&"arena_fire_mode")
		elif i == lab._f(6):
			Input.action_release(&"arena_fire_mode")
		elif i == lab._f(18):
			changed[0] = me.arsenal.current().fire_mode_index != was
			Input.action_press(&"arena_fire")
		elif i == lab._f(30):
			Input.action_release(&"arena_fire"), res)
	Input.action_release(&"arena_fire")
	_restore_mode(me, def, was)
	if not changed[0]:
		return {"status": "missing", "why": "the fire-mode key did not change the mode"}
	return res


## One attachment fitted through the panel's request path, its clip, then the old fitting back.
static func _fitted(lab, a: String, me, id: StringName, def: GSWeaponDef, wdir: String, res: Dictionary) -> Dictionary:
	lab._extra_fail.clear()
	var parts := a.substr(a.find("_") + 1).trim_suffix("_ads").trim_suffix("_idle")
	var mount := StringName(parts.get_slice("_", 0))
	var att := StringName(parts.substr(parts.find("_") + 1))
	await lab._ensure_in_hand(me, id, def)
	var slot: int = me.arsenal.current_slot()
	var was: StringName = me.arsenal.fitting_at(slot).attachment_on(mount)
	await _serve(lab, me, slot, mount, &"")
	var before := _drawn(lab, me)
	await _serve(lab, me, slot, mount, att)
	if me.arsenal.fitting_at(slot).attachment_on(mount) != att:
		res = {"status": "missing", "why": "the arsenal refused %s on %s" % [att, mount]}
	else:
		var drawn := AttachmentPack.art_path(att).get_file().get_basename()
		if not mount in UNDRAWN_MOUNTS and _drawn(lab, me) == before:
			lab._extra_fail.append("attachment not drawn: the gun looks the same with %s" % att)
		elif drawn != "" and drawn != String(att):
			lab._extra_fail.append("stand-in art: %s draws the %s model" % [att, drawn])
		if a.begins_with("fit_"):
			await lab._clip(wdir, "fp_" + a, lab._f(20), func(_i: int) -> void: pass, res)
		elif not lab._art_can_aim(id):
			res = {"status": "missing", "why": "takes a sight but has no aim-down-sights"}
		else:
			await lab._clip(wdir, "fp_" + a, lab._f(70), func(i: int) -> void:
				if i == lab._f(3):
					Input.action_press(&"arena_aim")
				elif i == lab._f(18) and mount == &"canted":
					var press := InputEventAction.new()
					press.action = &"arena_scope_zoom"
					press.pressed = true
					Input.parse_input_event(press)
				elif i == lab._f(36):
					Input.action_release(&"arena_aim"), res)
			Input.action_release(&"arena_aim")
	await _serve(lab, me, slot, mount, was)
	return res


## Fits [param att] (empty takes the part off) through the request path, so the remembered fitting changes with it.
static func _serve(lab, me, slot: int, mount: StringName, att: StringName) -> void:
	if me.arsenal.fitting_at(slot).attachment_on(mount) == att:
		return
	var _served := FcAttach.serve(me.arsenal, GSNetReader.new(FcAttach.write_request(slot, mount, att)))
	await lab._wait(0.5)


## The visible meshes of the gun in hand, as a sorted signature.
static func _drawn(lab, me) -> PackedStringArray:
	var out := PackedStringArray()
	var view = lab._view_model(me)
	var weapon: Node3D = view.weapon_node() if view != null else null
	if weapon == null:
		return out
	for node in weapon.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.is_visible_in_tree() and mesh.mesh != null:
			var holder := mesh.get_parent() as Node3D
			out.append("%s/%s %s %s %s" % [holder.get_parent().name, mesh.name, mesh.mesh.get_aabb(), mesh.position, holder.scale])
	out.sort()
	return out


## Adds one frame's moved gun parts, muzzle flash and casing count to [param out]. [param base] is the clip's first frame.
static func probe(me, weapon: Node3D, base: Dictionary, out: Dictionary) -> void:
	if weapon != null:
		var moved: Array = []
		if base.get("weapon") != weapon.get_instance_id():
			base.clear()
			base["weapon"] = weapon.get_instance_id()
			base["parts"] = _part_poses(weapon)
		else:
			var now := _part_poses(weapon)
			for path: String in base["parts"]:
				var from: Array = base["parts"][path]
				if not from[1]:
					continue
				if not now.has(path) or not now[path][1] or not (now[path][0] as Transform3D).is_equal_approx(from[0]):
					moved.append(path)
		out["parts"] = moved.slice(0, 6)
	var rig: Variant = me.get(&"weapons")
	var fx: Variant = rig.call(&"shot_fx") if rig != null and rig.has_method(&"shot_fx") else null
	if fx == null:
		return
	out["cases"] = int(fx.shell_count())
	var flash := false
	for entry: Dictionary in fx._live:
		flash = flash or entry.get("kind") in [&"flash", &"petal", "flash", "petal"]
	var pack: Variant = fx.get(&"_pack_node")
	if pack is Node3D and is_instance_valid(pack):
		flash = flash or (pack as Node3D).is_visible_in_tree()
	out["flash"] = flash


## Each node of the gun that draws something (and each bone): path to [local pose, visible].
static func _part_poses(weapon: Node3D) -> Dictionary:
	var out := {}
	for node in weapon.find_children("*", "Node3D", true, false):
		var part := node as Node3D
		if part is Skeleton3D:
			var skeleton := part as Skeleton3D
			for b in skeleton.get_bone_count():
				out["%s:%s" % [weapon.get_path_to(part), skeleton.get_bone_name(b)]] = [skeleton.get_bone_pose(b), true]
		elif part is MeshInstance3D or not part.find_children("*", "MeshInstance3D", true, false).is_empty():
			out[str(weapon.get_path_to(part))] = [part.transform, part.visible]
	return out


## The failures of clip [param a] that need the weapon's rules: nothing animates, a part that must move does not, no
## muzzle flash or casing, or the stand-in model is still drawn.
static func checks(frames: Array, a: String, id: StringName, def: GSWeaponDef) -> PackedStringArray:
	var fail := PackedStringArray()
	if frames.is_empty() or a.begins_with("avatar") or a.begins_with("unarmed"):
		return fail
	if a == "idle" and Modern.rows().has(id) and not AwWeaponArt._OWN.has(id):
		fail.append("stand-in art: draws the %s model" % Modern.rows()[id].get("stand"))
	var kind := "ads" if a.begins_with("sight_") else a
	var part_moved := false
	var flash := false
	var cased := false
	for f: Dictionary in frames:
		part_moved = part_moved or not (f.get("parts", []) as Array).is_empty()
		flash = flash or bool(f.get("flash", false))
		cased = cased or int(f.get("cases", 0)) > int((frames[0] as Dictionary).get("cases", 0))
	if MOVING.has(kind) and not part_moved and not _moved(frames):
		fail.append("missing animation: neither the weapon nor the hands move")
	if kind.begins_with("reload") and not part_moved:
		fail.append("part not moving: no gun part moves in the reload")
	if kind in ["fire", "single_fire", "auto_fire"] and not _thrown(def):
		var art := AwWeaponArtTable.get_art(id)
		var shot: Dictionary = AwShotFx.FLASH.get(AwWeaponSound.class_for(id, GSWeaponOutcome.KIND_SHOT), {})
		if not shot.is_empty() and not flash:
			fail.append("no muzzle flash")
		if shot.has("case") and art != null and art.ejects:
			if not cased:
				fail.append("no casing ejected")
			if not part_moved:
				fail.append("part not moving: the action does not cycle" + ("" if art.cycle_style != &"" else " (no cycle_style on the art row)"))
	return fail


## Drops the verdicts that do not apply to [param def]: a grenade or mine has no barrel to turn sideways.
static func excuse(fail: Array, def: GSWeaponDef) -> void:
	if _thrown(def):
		for i in range(fail.size() - 1, -1, -1):
			if str(fail[i]).begins_with("weapon turned sideways"):
				fail.remove_at(i)


static func _moved(frames: Array) -> bool:
	var first: Dictionary = frames[0]
	for f: Dictionary in frames:
		for key: String in ["weapon", "Middle1.R", "Middle1.L"]:
			if f.has(key) and first.has(key) and _vec(f[key]).distance_to(_vec(first[key])) > MOVE_M:
				return true
		if f.has("weapon_q") and first.has("weapon_q"):
			var dot := 0.0
			for i in 4:
				dot += float(f["weapon_q"][i]) * float(first["weapon_q"][i])
			if rad_to_deg(2.0 * acos(minf(absf(dot), 1.0))) > MOVE_DEG:
				return true
		if f.get("weapon_id") != first.get("weapon_id"):
			return true
	return false


static func _vec(v: Variant) -> Vector3:
	return v if v is Vector3 else Vector3(v[0], v[1], v[2])
