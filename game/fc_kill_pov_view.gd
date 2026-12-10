extends "fc_kill_pov_arms.gd"

## The killer's own screen over a replay camera: their viewmodel, crosshair and ammo, from the recorded aux.

const KillPov := preload("fc_kill_pov.gd")
const FcPlayer := preload("fc_player.gd")
const FcKillPovRecoil := preload("fc_kill_pov_recoil.gd")
const FcRecoilView := preload("fc_recoil_view.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")
const FcHitchCvars := preload("fc_hitch_cvars.gd")
const AMMO_FONT := 22
## Metres per second the lens may slide out of a wall.
const EASE_SPEED := 6.0

## Layers the replay lens must stay out of (world and props); 0 skips the clearance.
var world_mask := 0
var feel_rules: AwViewFeel = null
var ads_rules: AwAdsRules = null

var hands: AwViewModel = null
var flashes: AwShotFx = null
## The killer's arms on gs-player-char's rig, as the live view draws them; null below its API 8.
var arms: GSPlayerViewArms = null

var _grip: GSViewGrip = null
## Returns [key, look] of the killer now playing; unset draws a stock person.
var killer_look_fn: Callable = Callable()
var _boxes: Dictionary = {}
## Whose look [member arms] was built with; it parks under that key, so a kill by the same person reuses the rig.
var _arms_key := ""
## The shown arms' fit to the gun, as the live view keeps it ([method FcViewArms.follow_model]): the gun's drawn depth
## and pose from the last hands_reached, and the rig's own lean.
var _depth := 1.0
var _pose: StringName = &""
var _own_lean := 0.4
var _has_min_depth := false
var _has_draw_depth := false
var crosshair: GSCrosshair = null
var label: Label = null

var _camera: Camera3D = null
## View models parked under this layer, hidden and stopped: built in advance and kept after a kill with the
## weapon they drew, so a kill starts by moving nodes, not by making them (KillerHands and its weapon cost 100-430 ms).
var _rigs: Array[AwViewModel] = []
## The flash pool, crosshair and ammo line of the last kill, parked for the next.
var _spare_fx: AwShotFx = null
var _spare_crosshair: GSCrosshair = null
var _spare_label: Label = null
var _warm_rig: AwViewModel = null
## The guns in the players' hands, gathered by [method warm_held] (reused).
var _held: Array[StringName] = []
var _push := Vector3.ZERO
var _hits := -1.0
## The killer's recoil, shot by shot, on the replay camera.
var recoil := FcKillPovRecoil.new()


func _init() -> void:
	layer = 4


## Draws one frame of the killer's screen; {} ends it.
func present(view: Dictionary) -> void:
	if view.is_empty():
		_end()
		return
	var cam: Camera3D = view["camera"]
	var aux: PackedFloat32Array = view["aux"]
	if aux.size() < GSKillViewRing.AUX:
		aux.resize(GSKillViewRing.AUX)
	var behind: bool = view.get("behind", false)
	var own: Variant = view.get("crosshair")
	if own is CanvasItem:
		(own as CanvasItem).visible = false
	if cam != _camera:
		_start(cam, KillPov.weapon_of(aux[0]))
	KillPov.mark_replay_camera(cam, true)
	if not behind:
		_clear_lens(cam)
	visible = not behind
	if hands != null:
		hands.visible = not behind
		if arms != null:
			arms.visible = not behind
	_move_hands(aux, cam)
	if not behind:
		_kick(cam)
	_hud(aux, cam.fov)


## Pulls the lens out of any solid the recorded eye stood in or against; the move eases so a cut never snaps.
func _clear_lens(cam: Camera3D) -> void:
	if world_mask == 0 or not cam.is_inside_tree():
		return
	# The space is looked up once per replay camera, not a frame.
	if cam != _space_cam or _space == null:
		_space_cam = cam
		_space = cam.get_world_3d().direct_space_state  # perf-lint: allow singleton_lookup once per replay camera
	var want := KillPov.clear_eye(_space, cam.global_position, -cam.global_basis.z, world_mask)
	var step := want - cam.global_position
	# Out of a solid at once, back toward the recorded eye gradually.
	_push = step if step.length() >= _push.length() else _push.move_toward(step, EASE_SPEED * get_process_delta_time())
	cam.global_position += _push


## The killer's recoil and aim on the replay camera, as [code]FcPlayer.present[/code] puts them on a live one;
## the host or client places the camera afresh each frame, so nothing accumulates.
func _kick(cam: Camera3D) -> void:
	var punch := recoil.step(get_process_delta_time())
	if punch.is_finite():
		cam.rotate_object_local(Vector3.RIGHT, deg_to_rad(punch.x))
		cam.global_rotate(Vector3.UP, deg_to_rad(punch.y))
	cam.fov *= hands.aim_fov_scale()


func _start(cam: Camera3D, weapon: StringName = &"") -> void:
	var began := Time.get_ticks_usec()
	_end()
	_camera = cam
	_hits = -1.0
	recoil.clear()
	var took := Time.get_ticks_usec()
	hands = _take_rig(weapon)
	FcFrameProbe.add(&"killview_rig", took)
	hands.process_mode = Node.PROCESS_MODE_INHERIT
	hands.visible = true
	hands.name = "KillerHands"
	if feel_rules != null:
		hands.feel_rules = feel_rules
	hands.ads_rules = ads_rules
	if hands.get_parent() != null:
		hands.get_parent().remove_child(hands)
	cam.add_child(hands)
	_mount_arms(cam)
	flashes = _spare_fx if _live(_spare_fx) else _new_fx()
	_spare_fx = null
	if flashes.get_parent() != null:
		flashes.get_parent().remove_child(flashes)
	cam.add_child(flashes)
	crosshair = _spare_crosshair if _live(_spare_crosshair) else _new_crosshair()
	_spare_crosshair = null
	crosshair.visible = true
	label = _spare_label if _live(_spare_label) else _new_label()
	_spare_label = null
	label.text = ""
	_label_for = null
	_space_cam = null
	label.visible = true
	# A frame or so on, not this one: the next kill finds it built.
	get_tree().create_timer(0.5).timeout.connect(_prepare_spare)
	FcFrameProbe.add(&"killview_start", began)


## A parked view model already holding [param weapon]; else one holding nothing; else the oldest; else a new one.
func _take_rig(weapon: StringName) -> AwViewModel:
	var pick := -1
	for i in _rigs.size():
		if not _live(_rigs[i]):
			continue
		var held := _rigs[i].equipped()
		if weapon != &"" and held == weapon:
			pick = i
			break
		if pick < 0 or (held == &"" and _rigs[pick].equipped() != &""):
			pick = i
	if pick < 0:
		return _new_hands()
	var rig := _rigs[pick]
	_rigs.remove_at(pick)
	return rig


## Parks [param rig] under this layer, hidden and stopped; past [constant RIGS] the oldest goes.
func _park_rig(rig: AwViewModel) -> void:
	rig.aim(false)
	rig.on_reset()
	rig.visible = false
	rig.process_mode = Node.PROCESS_MODE_DISABLED
	rig.name = "SpareHands"
	if rig.get_parent() != self:
		if rig.get_parent() != null:
			rig.get_parent().remove_child(rig)
		add_child(rig, true)
	_rigs.append(rig)
	while _rigs.size() > rig_cap():
		var old: AwViewModel = _rigs.pop_front()
		if _live(old):
			old.queue_free()


func _new_fx() -> AwShotFx:
	var fx := AwShotFx.new()
	fx.name = "KillerShotFx"
	fx.catalogue = FcPlayer.weapon_catalogue()
	return fx


func _new_crosshair() -> GSCrosshair:
	var cross := GSCrosshair.new()
	cross.set_anchors_preset(Control.PRESET_FULL_RECT)
	cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(cross)
	return cross


func _new_label() -> Label:
	var line := Label.new()
	# Just above the killcam's bottom bar (16% of the height), which would cover it.
	line.anchor_left = 1.0
	line.anchor_right = 1.0
	line.anchor_top = 0.83
	line.anchor_bottom = 0.83
	line.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	line.grow_vertical = Control.GROW_DIRECTION_BEGIN
	line.offset_right = -40.0
	line.add_theme_font_size_override("font_size", AMMO_FONT)
	add_child(line)
	return line


## An unbuilt view model with its arms setting made, which [method _start] would otherwise make.
func _new_hands() -> AwViewModel:
	var model := AwViewModel.new()
	model.show_arms = not _shares_arms(model)
	model.hands_depth_comp = FcViewArms.hold_depth_comp
	# cl_equip_reuse: a parked rig keeps one put-away build; the rest go to the shared store, not one cache of six per rig (ten rigs).
	model.equip_cache_limit = preload("fc_hitch_cvars.gd").killview_rig_keeps()
	return model


func _exit_tree() -> void:
	# Parked arm rigs wait outside the tree, so nothing frees them with the view.
	for entry: Array in _parked_arms:
		var rig: Variant = entry[1]
		if rig != null and is_instance_valid(rig) and not (rig as Node).is_inside_tree():
			(rig as Node).free()
	_parked_arms.clear()


## The killer's [key, look]: their avatar's person, or a stock one when nobody is known.
func _killer_look() -> Array:
	var got: Variant = killer_look_fn.call() if killer_look_fn.is_valid() else null
	if got is Array and (got as Array).size() == 2 and got[1] is GSHumanoidLook:
		return got
	return ["", GSHumanoidLook.stock(1)]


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


## Builds the spare view model, arms, effects, crosshair and ammo line a kill would otherwise make on its first frame.
func prepare_spare() -> void:
	_prepare_spare()

func _prepare_spare() -> void:
	if not is_inside_tree():
		return
	for i in range(_rigs.size() - 1, -1, -1):
		if not _live(_rigs[i]):
			_rigs.remove_at(i)
	if _rigs.is_empty():
		var rig := _new_hands()
		add_child(rig)
		_park_rig(rig)
	_prune_arms()
	# Only while no kill shows arms: those park at its end, so a stock spare built now is a build thrown away.
	if _parked_arms.is_empty() and not _live(arms) and _shares_arms(_rigs[0]):
		_parked_arms.append(["", _new_arms(GSHumanoidLook.stock(1))])
	if not _live(_spare_fx) and flashes == null:
		# In the tree once, so its light and mesh pools are built here and not under the kill's camera.
		_spare_fx = _new_fx()
		add_child(_spare_fx)
	if not _live(_spare_crosshair) and crosshair == null:
		_spare_crosshair = _new_crosshair()
		_spare_crosshair.visible = false
	if not _live(_spare_label) and label == null:
		_spare_label = _new_label()
		_spare_label.visible = false


## Builds the arm rig of [param killer_id]'s look now and parks it under that key, so the kill view that follows mounts it
## and builds nothing: the rebuild of the stock spare with the killer's look was 32-38 ms of the view's first frame on
## staging02. Call it a beat after the kill, in a frame of its own. A rig already parked for that look, or one showing, stays.
func prepare_killer_arms(killer_id: int) -> void:
	if not is_inside_tree() or killer_id == 0 or _live(arms) or hands != null or rules == null:
		return
	var rig: AwViewModel = null
	for parked in _rigs:
		if _live(parked):
			rig = parked
			break
	if rig == null or not _shares_arms(rig):
		return
	var who := look_for(rules, killer_id)
	_prune_arms()
	for entry: Array in _parked_arms:
		if entry[0] == who[0]:
			return
	_park_arms(String(who[0]), _new_arms(who[1], _worn(String(who[0]))))


## Builds, under a loading cover, everything a kill would otherwise make on its first frame: a parked view
## model holding each of [param weapons] (at most [constant RIGS]), the arms, the flash pool, the crosshair
## and the ammo line. Returns the materials and meshes made, for the cover to draw once (their shaders).
## In one frame; a cover that spreads it calls [method warm_rigs] a slice a frame, then [method warm_collect].
func warm(weapons: Array) -> Array:
	if not is_inside_tree() or hands != null:
		return []
	var _done := warm_rigs(weapons, 0, -1)
	return warm_collect()


## [method warm]'s builds from index [param from] of [param weapons] until [param until_msec] (-1: all of them), at least
## one a call: the starting and scoped guns built in one frame were 1416 ms on staging02. Returns the next index;
## [code]weapons.size()[/code] when done or past the cap.
func warm_rigs(weapons: Array, from: int, until_msec: int) -> int:  # perf-lint: allow untyped_array the ids come from FcContent.default_loadout and the art table's keys (plain Arrays); once a load, under the cover
	if not is_inside_tree() or hands != null:
		return weapons.size()
	if from == 0:
		_prepare_spare()
	var table := AwWeaponArtTable.table()
	var next := from
	while next < weapons.size():
		var id: Variant = weapons[next]
		next += 1
		var art: Variant = table.get(id)
		if not (art is AwWeaponVisual) or _holds(id):
			continue
		var rig: AwViewModel = null
		for parked in _rigs:
			if _live(parked) and parked.equipped() == &"":
				rig = parked
				break
		if rig == null:
			if _rigs.size() >= rig_cap():
				return weapons.size()
			rig = _new_hands()
			add_child(rig)
			_park_rig(rig)
		if feel_rules != null:
			rig.feel_rules = feel_rules
		rig.ads_rules = ads_rules
		var _drawn := rig.equip(art as AwWeaponVisual)
		if until_msec >= 0 and Time.get_ticks_msec() >= until_msec:
			break
	return next


## The materials and meshes of the parked view models, arms and flash pool [method warm_rigs] built, for the cover to draw once.
func warm_collect() -> Array[Resource]:
	var out: Array[Resource] = []
	if not is_inside_tree() or hands != null:
		return out
	for rig in _rigs:
		if _live(rig):
			GSRenderWarmup.collect(rig, out)
	for entry: Array in _parked_arms:
		if _live(entry[1]):
			GSRenderWarmup.collect(entry[1], out)
	if _live(_spare_fx):
		GSRenderWarmup.collect(_spare_fx, out)
	return out


## Holds each of [param ids] once on a scratch view model set up as a killer's hands are, from index [param from] until [param until_msec]: the view model's mesh work (sight cut, hand reach, magazine carve) is cached by its rules,
## so a killer's weapon outside the parked [constant RIGS] costs a swap, not a build (350 ms mid-match in the owner's profile). Returns the next index; [code]ids.size()[/code] when done.
func warm_meshes(ids: Array, from: int, until_msec: int) -> int:
	if not is_inside_tree():
		return ids.size()
	if not _live(_warm_rig):
		_warm_rig = _new_hands()
		_warm_rig.visible = false
		add_child(_warm_rig)
	if feel_rules != null:
		_warm_rig.feel_rules = feel_rules
	_warm_rig.ads_rules = ads_rules
	var table := AwWeaponArtTable.table()
	var next := from
	while next < ids.size():
		var art: Variant = table.get(ids[next])
		if art is AwWeaponVisual:
			var _drawn := _warm_rig.equip(art as AwWeaponVisual)
		next += 1
		if Time.get_ticks_msec() >= until_msec:
			break
	if next >= ids.size():
		_warm_rig.queue_free()
		_warm_rig = null
	return next


## cl_killview_cache: parks a view model holding one gun some player has in hand that no parked one holds, so a kill
## with it swaps rather than equips. The load parks only the starting and scoped guns (every gun in the table was
## +247 MB RSS and 1.2 s of load on dm_pit); the rest follow what is actually carried. Past the cap the oldest parked
## rig whose gun nobody holds takes it, and when every parked gun is in a hand nothing is built. One build a call;
## true when nothing was built.
func warm_held() -> bool:
	if not FcHitchCvars.killview_cache or not is_inside_tree() or hands != null or rules == null or not rules.has_method(&"players"):
		return true
	_held.clear()
	for person: Variant in rules.call(&"players"):
		var p := person as FcPlayer
		if p == null or p.arsenal == null:
			continue
		var def := p.arsenal.current_def()
		if def != null and not _held.has(def.id):
			_held.append(def.id)
	return park_held(_held)


## [method warm_held]'s step for the guns [param held] in hand: one parked view model built or re-equipped for the first
## of them none holds; true when nothing was built.
func park_held(held: Array[StringName]) -> bool:
	if held != _held:
		_held.assign(held)
	var table := AwWeaponArtTable.table()
	if _slice_id != &"":
		return _slice_step(table.get(_slice_id) as AwWeaponVisual)
	for id in _held:
		if not (table.get(id) is AwWeaponVisual):
			continue
		if _holds(id):
			continue
		var rig := _held_rig()
		if rig == null:
			return true
		if feel_rules != null:
			rig.feel_rules = feel_rules
		rig.ads_rules = ads_rules
		if slice_builds and not GSPlatform.is_headless() and _slice_begin(rig, id, table[id] as AwWeaponVisual):
			return false
		var _drawn := rig.equip(table[id] as AwWeaponVisual)
		return false
	return true


## cl_killview_slice: a gun nobody has built yet is built on its parked rig a stage a call ([method AwViewModel.prewarm_step], the
## stages the loading cover's own prewarm runs), and only then equipped, which takes the finished build back whole. One call
## equipping it cold was a 694 ms frame (a 505 ms sight cut, 84 ms of albedo means) the first time anyone held a gun the cover had not built.
static var slice_builds := true
## The gun [method park_held] is building a stage a call, and the rig doing it.
var _slice_id: StringName = &""
var _slice_rig: AwViewModel = null


## Whether [method park_held]'s rig has a gun's build in the shared store of finished prewarms, so equipping it is a put-back.
func _built(rig: AwViewModel, art: AwWeaponVisual) -> bool:
	return AwViewModel.prewarmed.has(rig._equip_key(art))


## Starts the staged build of [param id] on [param rig]; true when stages remain (this call did the head).
func _slice_begin(rig: AwViewModel, id: StringName, art: AwWeaponVisual) -> bool:
	if _built(rig, art) or not rig.prewarm_begin(art):
		return false
	_slice_id = id
	_slice_rig = rig
	return true


## One more stage of the build [method _slice_begin] started; false once the rig stands empty with the build stored, and [method park_held] then equips it.
func _slice_step(art: AwWeaponVisual) -> bool:
	if art == null or not is_instance_valid(_slice_rig) or not _slice_rig.prewarm_step():
		_slice_id = &""
		return art == null
	return false


## True while a gun's staged build is part done; the warm-up then steps it every frame instead of every 24th.
func held_building() -> bool:
	return _slice_id != &""


## The parked rig [method warm_held] equips, moved to the newest: an empty one; else a new one under the cap; else the
## oldest holding a gun nobody has in hand; else null.
func _held_rig() -> AwViewModel:
	var pick := -1
	var spare := -1
	for i in _rigs.size():
		if not _live(_rigs[i]):
			continue
		var held := _rigs[i].equipped()
		if held == &"":
			pick = i
			break
		if spare < 0 and not _held.has(held):
			spare = i
	if pick < 0 and _rigs.size() < rig_cap():
		var made := _new_hands()
		add_child(made)
		_park_rig(made)
		return made
	if pick < 0:
		pick = spare
	if pick < 0:
		return null
	var rig := _rigs[pick]
	_rigs.remove_at(pick)
	_rigs.append(rig)
	return rig


## View models kept parked: [constant RIGS], or one per weapon up to FcHitchCvars.KILLVIEW_RIGS with cl_killview_cache.
static func rig_cap() -> int:
	return FcHitchCvars.KILLVIEW_RIGS if FcHitchCvars.killview_cache else RIGS


## Mid-replay, the killer changed gun: the parked view model already holding [param id] takes the place of the
## one showing, which parks. False when none holds it (the caller equips).
func _swap_rig(id: StringName) -> bool:
	if not FcHitchCvars.killview_cache:
		return false
	var pick := -1
	for i in _rigs.size():
		if _live(_rigs[i]) and _rigs[i].equipped() == id:
			pick = i
			break
	if pick < 0:
		return false
	var cam := hands.get_parent()
	var rig := _rigs[pick]
	_rigs.remove_at(pick)
	if hands.has_signal(&"hands_reached") and hands.hands_reached.is_connected(_on_hands):
		hands.hands_reached.disconnect(_on_hands)
	_park_rig(hands)
	hands = rig
	hands.process_mode = Node.PROCESS_MODE_INHERIT
	hands.visible = true
	hands.name = "KillerHands"
	if feel_rules != null:
		hands.feel_rules = feel_rules
	hands.ads_rules = ads_rules
	if hands.get_parent() != null:
		hands.get_parent().remove_child(hands)
	cam.add_child(hands)
	_grip = null
	_depth = 1.0
	_pose = &""
	if arms != null and hands.has_signal(&"hands_reached"):
		FcViewArms.size_model(arms, hands)
		hands.hands_reached.connect(_on_hands)
	return true


func _holds(weapon: Variant) -> bool:
	for rig in _rigs:
		if _live(rig) and rig.equipped() == weapon:
			return true
	return false


## How many view models wait parked, and which weapons they hold (tests, the load timeline).
func parked() -> Array:
	var out: Array = []
	for rig in _rigs:
		if _live(rig):
			out.append(rig.equipped())
	return out


## Whether the shared arm rig draws the hands; the view model's own sleeves are then built off, not left drawn under the gun.
func _shares_arms(model: AwViewModel = null) -> bool:
	var m := model if model != null else hands
	return GSAddonApi.build_level("gs_player_char") >= FcViewArms.NEEDS_LEVEL and m.has_signal(&"hands_reached")


func _mount_arms(cam: Camera3D) -> void:
	if not _shares_arms():
		return
	var who := _killer_look()
	var key := String(who[0])
	var pick := _arms_pick(key)
	if pick >= 0:
		arms = _parked_arms[pick][1]
		var built_for: String = _parked_arms[pick][0]
		_parked_arms.remove_at(pick)
		if arms.has_method(&"set_look_override"):
			arms.set_look_override(FcViewArms.arm_set_look(rules, _arm_set))
		# Another killer's parked rig: a rebuild with this look, not a new rig.
		if built_for != key:
			var rebuilt := Time.get_ticks_usec()
			FcViewArms.dress_killer(arms, who[1], _worn(key))
			arms.build(who[1], 1.8)
			FcFrameProbe.add(&"killview_arms_rebuild", rebuilt)
	else:
		var made := Time.get_ticks_usec()
		arms = _new_arms(who[1], _worn(key))
		FcFrameProbe.add(&"killview_arms_new", made)
	_arms_key = key
	arms.name = "KillerArms"
	arms.visible = true
	if arms.get_parent() != null:
		arms.get_parent().remove_child(arms)
	cam.add_child(arms)
	# A parked rig comes back with the last kill's fitted lean; its own is kept on it from the first mount.
	if not arms.has_meta(&"fc_own_lean"):
		arms.set_meta(&"fc_own_lean", arms.max_lean)
	_own_lean = float(arms.get_meta(&"fc_own_lean"))
	_has_min_depth = &"hand_min_depth" in arms
	_has_draw_depth = &"draw_depth" in arms
	_depth = 1.0
	_pose = &""
	FcViewArms.size_model(arms, hands)
	if not hands.hands_reached.is_connected(_on_hands):
		hands.hands_reached.connect(_on_hands)


## Builds, off any kill, the arm rig of one player whose look no parked rig has, so the kill by them moves nodes and
## builds nothing (a web frame paid 146-149 ms for it, the first death by each bot, in the owner's profile). One rig
## a call; true when every player's look is parked, the pool is full, or a kill is showing.
func warm_killers() -> bool:
	if not is_inside_tree() or _live(arms) or rules == null or not rules.has_method(&"players"):
		return true
	if _building_arms != null:
		return _step_arms()
	if _rigs.is_empty() or not _live(_rigs[0]) or not _shares_arms(_rigs[0]):
		return false
	_prune_arms()
	if _parked_arms.size() >= RIGS:
		return true
	var parked_keys: Dictionary[String, bool] = {}
	for entry: Array in _parked_arms:  # perf-lint: allow untyped_array a parked [key, rig] pair
		parked_keys[entry[0]] = true
	for person: Variant in rules.call(&"players"):
		var id := int((person as Object).get(&"player_id")) if person is Object else 0
		if id == 0:
			continue
		var who: Array = look_for(rules, id)  # perf-lint: allow untyped_array look_for's [key, look] pair
		var key: String = who[0]
		if parked_keys.has(key):
			continue
		_begin_arms(key, who[1])
		return false
	return true


func _on_hands(anchor: Node3D, grip: Vector3, fore: Vector3, pose: StringName) -> void:
	if arms == null:
		return
	_depth = FcViewArms.drawn_depth(anchor)
	_pose = pose
	var one: bool = pose in FcViewArms.ONE_HAND
	if _grip == null or _grip.anchor != anchor or _grip.is_two_hand() == one:
		_grip = GSViewGrip.one_hand(anchor, grip) if one else GSViewGrip.two_hand(anchor, grip, fore)
		arms.set_held(_grip)
	_grip.grip = grip
	if not one:
		_grip.support = fore
	_grip.bounds = AABB() if pose == &"melee" else FcViewArms.weapon_bounds(hands, _boxes)
	FcViewArms.fit_fingers(_grip, pose, hands, AwWeaponArtTable.table().get(hands.equipped()))


func _move_hands(aux: PackedFloat32Array, cam: Camera3D) -> void:
	var id := KillPov.weapon_of(aux[0])
	if id != &"" and hands.equipped() != id:
		var art: Variant = AwWeaponArtTable.table().get(id)
		if art is AwWeaponVisual:
			var began := Time.get_ticks_usec()
			if _swap_rig(id):
				FcFrameProbe.add(&"killview_swap", began)
			else:
				var _drawn := hands.equip(art as AwWeaponVisual)
				FcFrameProbe.add(&"killview_equip", began)
	hands.aim(aux[1] > 0.5)
	var flags := int(aux[10])
	var look := cam.global_basis.get_euler()
	hands.drive(Vector2(rad_to_deg(look.y), rad_to_deg(look.x)), aux[11], flags & KillPov.GROUNDED != 0 or aux[11] == 0.0, flags & KillPov.CROUCHED != 0)
	for outcome in recoil.shots(aux, get_process_delta_time()):
		_fired(id, outcome, cam)
	hands.advance(get_process_delta_time())
	if arms != null:
		FcViewArms.follow_model(arms, hands, _depth, _pose, _own_lean, _has_min_depth, _has_draw_depth)
		arms.visible = hands.visible and not hands.arms_hidden_by_scope()
		arms.tick(aux[11], get_process_delta_time())


## A round in the replay: its kick through the view model's spring and the camera's share, and the muzzle flash.
func _fired(id: StringName, outcome: GSWeaponOutcome, cam: Camera3D) -> void:
	hands.on_used(outcome)
	recoil.kick(outcome)
	if flashes != null:
		_fire_fx(id, outcome, cam)


## The killer's round drawn as the killer saw it: the first-person flash (additive, riding the kicking muzzle), the tracer from the muzzle to where the
## eye's ray lands, and the spent case, the same calls the live rig makes (a remote flash is a watcher's: depth-tested, no tracer origin, no brass).
func _fire_fx(id: StringName, outcome: GSWeaponOutcome, cam: Camera3D) -> void:
	var shot := GSShot.new()
	shot.origin = cam.global_position
	shot.direction = -cam.global_basis.z
	shot.max_range = 200.0
	outcome.shots.clear()
	outcome.shots.append(shot)
	flashes.first_person_flash_scale = hands.flash_scale()
	flashes.first_person_layer = hands.view_layer
	flashes.play_use(outcome, hands.muzzle_transform(), id, hands.muzzle_transform)
	if hands.ejects():
		flashes.play_eject(hands.eject_transform(), id, hands.eject_speed(), hands.eject_scale())


func _hud(aux: PackedFloat32Array, fov: float) -> void:
	crosshair.fov_degrees = fov
	crosshair.set_aim(aux[1])
	crosshair.set_spread(aux[6])
	if _hits >= 0.0 and aux[7] != _hits:
		crosshair.flash_hit()
	_hits = aux[7]
	# The ammunition text is built only when a count changes, not a string a frame.
	var mag := int(aux[4])
	var reserve := int(aux[5])
	var any := aux[4] > 0.0 or aux[5] > 0.0
	if label != _label_for or mag != _label_mag or reserve != _label_reserve or any != _label_any:
		_label_for = label
		_label_mag = mag
		_label_reserve = reserve
		_label_any = any
		label.text = "%d / %d" % [mag, reserve] if any else ""  # perf-lint: allow all only when a count changes


## What [method _hud] last wrote, and into which label (a parked label comes back with its old text).
var _label_for: Label = null
var _label_mag := 0
var _label_reserve := 0
var _label_any := false
## The replay camera's physics space ([method _clear_lens]).
var _space_cam: Camera3D = null
var _space: PhysicsDirectSpaceState3D = null


## Ends the killer's screen. Its nodes are parked for the next kill, not freed: the next one then makes nothing.
func _end() -> void:
	if _live(hands):
		if hands.has_signal(&"hands_reached") and hands.hands_reached.is_connected(_on_hands):
			hands.hands_reached.disconnect(_on_hands)
		_park_rig(hands)
	hands = null
	if _live(arms):
		# Outside the tree, as a spare rig waits ([method _exit_tree] frees it).
		if arms.get_parent() != null:
			arms.get_parent().remove_child(arms)
		arms.visible = false
		# Drop the grip so the next kill refits (and stays hidden until fitted) instead of reusing a stale fit.
		arms.set_held(null)
		_park_arms(_arms_key, arms)
	arms = null
	_arms_key = ""
	_grip = null
	_push = Vector3.ZERO
	if _live(flashes):
		flashes.stop_flashes()
		if flashes.get_parent() != null:
			flashes.get_parent().remove_child(flashes)
		if _live(_spare_fx) or not is_inside_tree():
			flashes.queue_free()
		else:
			add_child(flashes)
			_spare_fx = flashes
	flashes = null
	if _live(crosshair):
		crosshair.visible = false
		_spare_crosshair = crosshair
	crosshair = null
	if _live(label):
		label.visible = false
		_spare_label = label
	label = null
	KillPov.mark_replay_camera(_camera, false)
	_camera = null


## Puts the killer's screen under [param parent] and hands it to a kill view or killcam host as its `present_fn`.
## Its spare is built at the end of this frame, unless [param defer_spare] is false: then the caller builds it
## with [method prepare_spare] (a client that draws, a frame each: two in one frame made a 414 ms frame).
static func mount(parent: Node, game: Object, target: Object, label: String, defer_spare := true) -> Node:
	var view := new()
	view.name = label
	view.feel_rules = game.get(&"feel_rules") as AwViewFeel
	view.ads_rules = game.get(&"ads_rules") as AwAdsRules
	var feel: Variant = game.get(&"combat_feel")
	if feel != null:
		view.recoil.rules = feel.get(&"recoil") as GSWeaponRecoilRules
	view.recoil.catalogue = FcPlayer.weapon_catalogue()
	var rate: Variant = game.get(&"tick_rate")
	if rate != null:
		view.recoil.tick_rate = int(rate)
	var stack: Variant = game.get(&"player_stack")
	if stack != null and stack.physics != null and stack.physics.layout != null:
		var layers: Array[StringName] = [&"world", &"prop"]
		view.world_mask = stack.physics.layout.mask_of(layers)
	view.rules = game
	view.killer_look_fn = func() -> Array: return look_for(game, killer_of(target))
	parent.add_child(view)
	target.set(&"present_fn", view.present)
	# The first kill view found its 30-odd view-model nodes unbuilt (KillerHands, 125 ms); build the spare now, off the kill's frame.
	if defer_spare:
		view._prepare_spare.call_deferred()
	return view
