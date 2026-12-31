extends RefCounted


## The kill view's scratch-rig weapon warm-up, split out of fc_kill_pov_view.gd (file size gate).


## Holds each of [param ids] once on a scratch view model set up as a killer's hands are, from index [param from] until [param until_msec]: the view model's mesh work (sight cut, hand reach, magazine carve) is cached by its rules,
## so a killer's weapon outside the parked [constant RIGS] costs a swap, not a build (350 ms mid-match in the owner's profile). Returns the next index; [code]ids.size()[/code] when done.
static func meshes(view: Node, ids: Array, from: int, until_msec: int) -> int:
	if not view.is_inside_tree():
		return ids.size()
	if not view._live(view._warm_rig):
		view._warm_rig = view._new_hands()
		view._warm_rig.visible = false
		view.add_child(view._warm_rig)
	if view.feel_rules != null:
		view._warm_rig.feel_rules = view.feel_rules
	view._warm_rig.ads_rules = view.ads_rules
	var table := AwWeaponArtTable.table()
	var next := from
	while next < ids.size():
		var art: Variant = table.get(ids[next])
		if art is AwWeaponVisual:
			var _drawn: GSResult = view._warm_rig.equip(art as AwWeaponVisual)
		next += 1
		if Time.get_ticks_msec() >= until_msec:
			break
	if next >= ids.size():
		view._warm_rig.queue_free()
		view._warm_rig = null
	return next
