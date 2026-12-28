extends CanvasLayer

## The kill view's pool of killers' arm rigs, split out of fc_kill_pov_view.gd: built ahead (in stages where
## gs-player-char has GSPlayerViewArms.build_step), parked outside the tree, and taken by the kill that needs one.

const FcViewArms := preload("fc_view_arms.gd")
const FcPlayer := preload("fc_player.gd")
const FcAttach := preload("fc_attach.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")
## Most view models kept parked between kills (each holds one weapon, built).
const RIGS := 4
## Longest a kill waits for its killer's part-built rig before another is dressed instead.
const FINISH_WAIT_MS := 200
## Most ticks [method _fit_now] spends on one rig (GSPlayerViewArms shows one past its FIT_TICKS).
const FIT_TICKS_MOST := 8
## The game whose `fp_arms` rule may put one arm set on everybody (see FcViewArms.arm_set_look).
var rules: Object = null
var _arm_set: Array = []
## Arm rigs parked outside the tree as [key, rig], oldest first, each built with one killer's look ("" a stock
## spare): a kill by anyone parked moves nodes and builds nothing (an arms build was 25-33 ms of a web frame, at the
## kill and again for the old stock spare 0.5 s on). Past [constant RIGS] the oldest goes.
var _parked_arms: Array = []
## A killer's arm rig mid-way through a staged build (GSPlayerViewArms.build_step, gs-player-char 67), and its key.
var _building_arms: GSPlayerViewArms = null
var _building_key := ""
## The killer asked for while another's arm rig was being built; prepared when that one is parked.
var _next_killer := 0
## The half-built rig a killer's own set aside, as [key, rig]; it goes on once theirs is parked.
var _aside_arms: Array = []
## The bodies whose arms were built once, so their stripped mesh is cached and any later rig of theirs is cheap.
var _built_bodies: Dictionary[StringName, bool] = {}
## The scratch view model building a gun in stages before a parked one takes it, the gun, and the one asked for meanwhile.
var _stage_rig: AwViewModel = null
var _stage_art: AwWeaponVisual = null
var _next_art: AwWeaponVisual = null


static func _live(node: Variant) -> bool:
	return node != null and is_instance_valid(node) and not (node as Node).is_queued_for_deletion()


## Whether the rig parked under [param key] (FcKillPovView.look_for's) draws a team body as the live view does, its arms
## only: the key names a worn body and the server's arm set is off.
func _worn(key: String) -> bool:
	return key.contains("|") and FcViewArms.arm_set_look(rules, _arm_set) == null


## An arm rig built with [param look], drawn as the server's arm set while one is on; [method _mount_arms] puts it under the replay camera.
## [param worn]: see [method _worn].
func _new_arms(look: GSHumanoidLook, worn := false) -> GSPlayerViewArms:
	var rig := GSPlayerViewArms.new()
	if rig.has_method(&"set_look_override"):
		rig.set_look_override(FcViewArms.arm_set_look(rules, _arm_set))
	FcViewArms.tune(rig)
	_hide_until_fitted(rig)
	FcViewArms.dress_killer(rig, look, worn)
	add_child(rig)
	rig.build(look, 1.8)
	remove_child(rig)
	return rig


## True while a killer's arm rig or a gun is part built; the warm-up then steps it every frame instead of every 24th.
func arms_building() -> bool:
	return _building_arms != null or _stage_art != null


## Starts [param key]'s arm rig as a staged build, one stage a warm turn, so no frame pays the whole 25-33 ms
## (145 ms on the web); an older gs-player-char without build_step builds it whole.
func _begin_arms(key: String, look: GSHumanoidLook) -> void:
	var rig := GSPlayerViewArms.new()
	if not rig.has_method(&"build_step"):
		rig.free()
		_park_arms(key, _new_arms(look, _worn(key)))
		return
	if rig.has_method(&"set_look_override"):
		rig.set_look_override(FcViewArms.arm_set_look(rules, _arm_set))
	FcViewArms.tune(rig)
	_hide_until_fitted(rig)
	FcViewArms.dress_killer(rig, look, _worn(key))
	add_child(rig)
	rig.call(&"build_begin", look, 1.8)
	_building_arms = rig
	_building_key = key
	_built_bodies[look.body] = true


## Puts the part-built rig aside for a killer's own, which the kill view needs first; false when one is aside already.
func _set_arms_aside() -> bool:
	if not _aside_arms.is_empty():
		return false
	_aside_arms = [_building_key, _building_arms]
	_building_arms = null
	return true


## Takes up the rig set aside, if any.
func _resume_arms() -> void:
	if _aside_arms.is_empty():
		return
	_building_key = _aside_arms[0]
	_building_arms = _aside_arms[1] if _live(_aside_arms[1]) else null
	_aside_arms = []


## Finishes [param key]'s staged build in this frame, when it is the one going: its last stages, waiting out clips still on
## the worker for at most [constant FINISH_WAIT_MS], rather than building a second rig whole.
func _finish_arms(key: String) -> void:
	if not _aside_arms.is_empty() and _aside_arms[0] == key:
		var other := [_building_key, _building_arms]
		_resume_arms()
		_aside_arms = other if _live(other[1]) else []
	var until := Time.get_ticks_msec() + FINISH_WAIT_MS
	while _building_arms != null and _building_key == key and Time.get_ticks_msec() < until:
		_step_arms()


## One stage of the part-built rig; parked when done. False, so the warm-up keeps going.
func _step_arms() -> bool:
	var rig := _building_arms
	if not _live(rig):
		_building_arms = null
		_resume_arms()
		return false
	if not bool(rig.call(&"build_step")):
		return false
	_building_arms = null
	remove_child(rig)
	_park_arms(_building_key, rig)
	_resume_arms()
	return false


## The parked arm rig a kill by [param key] takes: one built with that look; else the stock spare; else, the pool
## full, the oldest (rebuilt); else -1 (a new rig, so the parked looks stay for their killers).
func _arms_pick(key: String) -> int:
	_prune_arms()
	var stock := -1
	for i in _parked_arms.size():
		if _parked_arms[i][0] == key:
			return i
		if _parked_arms[i][0] == "" and stock < 0:
			stock = i
	if stock >= 0:
		return stock
	return 0 if _parked_arms.size() >= RIGS else -1


## Drops parked arm rigs that are gone.
func _prune_arms() -> void:
	for i in range(_parked_arms.size() - 1, -1, -1):
		if not _live(_parked_arms[i][1]):
			_parked_arms.remove_at(i)


## Parks [param rig], built with [param key]'s look, as the newest; another parked under that key, and past
## [constant RIGS] the oldest, go.
func _park_arms(key: String, rig: GSPlayerViewArms) -> void:
	_prune_arms()
	for i in range(_parked_arms.size() - 1, -1, -1):
		if _parked_arms[i][0] == key and _parked_arms[i][1] != rig:
			(_parked_arms[i][1] as Node).free()
			_parked_arms.remove_at(i)
	_parked_arms.append([key, rig])
	while _parked_arms.size() > RIGS:
		var old: Node = _parked_arms.pop_front()[1]
		if _live(old):
			old.free()


## The killers whose arm rigs wait parked, oldest first ("" is the stock spare; tests, the load timeline).
func parked_arms() -> Array:
	_prune_arms()
	var out: Array = []
	for entry: Array in _parked_arms:
		out.append(entry[0])
	return out


## Keeps a kill-view rig hidden until its hands are fitted to the grip, as the live view does, so the first replayed
## frame never shows the unfitted rest pose (sleeves across the screen).
static func _hide_until_fitted(rig: GSPlayerViewArms) -> void:
	if &"hide_until_fitted" in rig:
		rig.set(&"hide_until_fitted", true)


## [method _hide_until_fitted] holds the sleeves back a few ticks from a new grip while the gun and gloves draw at once
## (footage-1224 12:36), so a kill view pays those ticks in the frame the grip arrives.
static func _fit_now(rig: GSPlayerViewArms, speed: float, delta: float) -> void:
	var drawn := rig.arms()
	if drawn == null or not rig.shown:
		return
	for _i in FIT_TICKS_MOST:
		if drawn.visible:
			return
		rig.tick(speed, delta)


# hot-script: hook wired once, when the kill view is mounted.
## The killer of [param target]'s kill: their arms' look, and their gun's fittings each time the replay shows another gun.
func _wire_killer(game: Object, target: Object) -> void:
	killer_look_fn = func() -> Array: return look_for(game, killer_of(target))
	recoil.on_weapon = func(id: StringName) -> void: _dress_killer_gun(killer_of(target), id)


# hot-script: hook once per weapon change in a replay.
## The optic and the rest of what the killer's [param id] wears, on the replayed view model: without it the replay aims
## down a bare gun where the killer saw a scope.
func _dress_killer_gun(killer: int, id: StringName) -> void:
	if hands == null or killer == 0 or rules == null or not rules.has_method(&"player_for"):
		return
	var p := rules.call(&"player_for", killer) as FcPlayer
	if p == null:
		return
	var fitting: GSWeaponFitting = null
	var arsenal := p.arsenal
	if p.mirrored:
		var catalogue := FcPlayer.weapon_catalogue()
		var def: GSWeaponDef = catalogue.get_def(id) if catalogue.has(id) else null
		if p.mirror_weapon == id and def != null and FcAttach.catalogue().code_bits(def) <= GSWeaponNetSync.FITTED_BITS:
			fitting = FcAttach.catalogue().decode(def, p.mirror_fitted)
	elif arsenal != null and arsenal.current() != null and arsenal.current().id() == id:
		fitting = arsenal.fitting_at(arsenal.current_slot())
	hands.set_fitting(fitting)


## The kill's killer, read from the kill view (its describe) or the final killcam (its last kill); 0 when neither says.
static func killer_of(target: Object) -> int:
	if target == null:
		return 0
	if target.has_method(&"describe"):
		var said: Variant = target.call(&"describe")
		if said is Dictionary and (said as Dictionary).has("killer"):
			return int(said["killer"])
	var buffer: Variant = target.get(&"buffer")
	if buffer is Object and (buffer as Object).has_method(&"last_event"):
		var kill: Variant = (buffer as Object).call(&"last_event", &"kill")
		if kill is Dictionary and (kill as Dictionary).has("data"):
			var data: Variant = kill["data"]
			if data is Dictionary:
				return int((data as Dictionary).get("killer", 0))
	return 0


## [key, look] for player [param id] of [param game], keyed like the live view's own arms.
static func look_for(game: Object, id: int) -> Array:
	var key := StringName("arena-player-%08d" % id)
	var player: Variant = game.call(&"player_for", id) if id != 0 and game != null and game.has_method(&"player_for") else null
	var avatar: GSAvatar = (player as Object).get(&"avatar") as GSAvatar if player is Object else null
	# A team body is part of the key, so a killer who changed sides is a rebuild of the parked rig.
	var team := int((player as Object).get(&"team")) if player is Object else -1
	var wear := FcTeamBodies.wear_key(team, id, avatar)
	var look := FcTeamBodies.look_of(avatar, key, team, id)
	# A team body's arms as the live view draws them (FcViewArms.team_look).
	return [String(key) if wear == "" else String(key) + "|" + wear, look if wear == "" else FcViewArms.arms_of(look)]
