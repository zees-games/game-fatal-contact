extends RefCounted

const FcHitchCvars := preload("fc_hitch_cvars.gd")
const FcPlayer := preload("fc_player.gd")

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


## Puts [param art] on a parked view model: whole, or in one move when its build waits in the shared store. False when none is free.
static func hold(view: Node, art: AwWeaponVisual) -> bool:
	var rig: AwViewModel = view._held_rig()
	if rig == null:
		return false
	_set_rules(view, rig)
	var _drawn := rig.equip(art)
	return true


## Begins the staged build of the first gun in [param view]'s `_held` that no parked view model holds; true when there is none.
static func begin_held(view: Node) -> bool:
	var table := AwWeaponArtTable.table()
	var held: Array[StringName] = view._held
	for id in held:
		if table.get(id) is AwWeaponVisual and not view._holds(id):
			return not begin_gun(view, table[id] as AwWeaponVisual)
	return true


## Begins the gun player [param killer_id] has in hand, ahead of the others, so the kill view swaps to it.
static func begin_killer_gun(view: Node, killer_id: int) -> void:
	var rules: Object = view.rules
	if not FcHitchCvars.killview_cache or not rules.has_method(&"player_for"):
		return
	var person := rules.call(&"player_for", killer_id) as FcPlayer
	var def := person.arsenal.current_def() if person != null and person.arsenal != null else null
	var art := AwWeaponArtTable.table().get(def.id) as AwWeaponVisual if def != null else null
	if art == null:
		return
	if view._stage_art != null and view._stage_art != art:
		view._next_art = art
		return
	var _begun := begin_gun(view, art)


## Begins [param art] on the scratch view model, a stage a [method gun_step]; false when held already or nothing is free to take it.
static func begin_gun(view: Node, art: AwWeaponVisual) -> bool:
	if view._stage_art != null or view._holds(art.id) or not _can_hold(view):
		return false
	if not view._live(view._stage_rig):
		view._stage_rig = view._new_hands()
		view._stage_rig.visible = false
		view.add_child(view._stage_rig)
	var rig: AwViewModel = view._stage_rig
	_set_rules(view, rig)
	view._stage_art = art
	var _more := rig.prewarm_begin(art)
	return true


## One stage of the gun being built; a parked view model takes it after the last. Always false: something was done.
static func gun_step(view: Node) -> bool:
	var rig: AwViewModel = view._stage_rig
	if rig.prewarm_step():
		return false
	var art: AwWeaponVisual = view._stage_art
	view._stage_art = null
	if not view._holds(art.id):
		var _parked := hold(view, art)
	var next: AwWeaponVisual = view._next_art
	view._next_art = null
	if next != null:
		var _begun := begin_gun(view, next)
	return false


## Whether FcKillPovView._held_rig would find a view model: an empty one, room for one more, or one whose gun nobody holds.
static func _can_hold(view: Node) -> bool:
	var rigs: Array[AwViewModel] = view._rigs
	if rigs.size() < int(view.rig_cap()):
		return true
	var held: Array[StringName] = view._held
	for rig in rigs:
		if view._live(rig) and not held.has(rig.equipped()):
			return true
	return false


## The rules are part of a stored build's key, so the scratch and the parked view model get the same ones.
static func _set_rules(view: Node, rig: AwViewModel) -> void:
	if view.feel_rules != null:
		rig.feel_rules = view.feel_rules
	if rig.ads_rules != view.ads_rules:
		rig.ads_rules = view.ads_rules
