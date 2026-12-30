## The held-weapon rows of headless_killcam.
extends RefCounted

const KillPovView := preload("../game/fc_kill_pov_view.gd")


## Owner video: the kill view showed Bot 3's machine pistol while Sorrel's battle rifle killed. A recording whose weapon hash reads empty
## (a remote killer whose mirrored weapon was not known yet) left the parked rig of the LAST kill's gun in the killer's hands. No known weapon: no gun.
static func rows(view: KillPovView, cam: Camera3D, aux: PackedFloat32Array) -> Array:
	var held := aux.duplicate()
	held[0] = float(String(&"machine_pistol").hash() & 0xFFFFFF)
	view.present.call({"camera": cam, "aux": held, "fov": 75.0, "behind": false})
	var first: StringName = view.hands.equipped() if view.hands != null else &"?"
	view.present.call({})
	var blank := aux.duplicate()
	blank[0] = 0.0
	view.present.call({"camera": cam, "aux": blank, "fov": 75.0, "behind": false})
	var shown: StringName = view.hands.equipped() if view.hands != null else &"none"
	view.present.call({})
	var out: Array = []
	out.append([first != &"" and shown == &"", "a kill view whose recorded weapon is unknown draws no stale gun from the last kill", "first=%s unknown=%s" % [first, shown]])
	# Owner footage: an Assault Rifle kill drawn in bare hands (or, shipped, the last kill's shotgun). The
	# kill event's weapon is drawn, whatever the recording holds (footage-2327: 4 of 7 kill views held another gun than the label named).
	view.kill_weapon = &"rifle"
	view.present.call({"camera": cam, "aux": blank, "fov": 75.0, "behind": false})
	var fallback: StringName = view.hands.equipped() if view.hands != null else &"none"
	view.present.call({})
	var other := held.duplicate()
	other[4] = 24.0
	other[5] = 120.0
	view.present.call({"camera": cam, "aux": other, "fov": 75.0, "behind": false})
	var named: StringName = view.hands.equipped() if view.hands != null else &"none"
	var borrowed: String = view.label.text
	view.present.call({})
	view.kill_weapon = &"no_such_gun"
	var dropped := view.kill_weapon
	view.kill_weapon = &""
	view.present.call({"camera": cam, "aux": held, "fov": 75.0, "behind": false})
	var recorded: StringName = view.hands.equipped() if view.hands != null else &"none"
	view.present.call({})
	out.append([fallback == &"rifle" and named == &"rifle" and borrowed == "" and recorded == &"machine_pistol" and dropped == &"",
		"the kill view holds the weapon that killed, without another gun's ammunition; with no art for it, the recorded one",
		"fallback=%s named=%s ammo=%s recorded=%s dropped=%s" % [fallback, named, borrowed, recorded, dropped]])
	return out
