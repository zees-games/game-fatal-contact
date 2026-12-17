extends "fc_client_model_warm.gd"

## The client's warm-up: the weapon views, flash scenes, effect pool, drop bodies and kill screens built a slice
## a frame under the loading cover, and the weapon-model preparation that goes with them.

## Whether the local weapon draws its own shot: true on a client shell carrying a fc-weapons with `AwShotFx`. Through
## `has_method`, because an older shell's copy of the rig has no `shot_fx` and a call by name would not compile there.
func weapon_draws_shots() -> bool:
	if player == null or player.weapons == null or not player.weapons.has_method(&"shot_fx"):
		return false

	return player.weapons.call(&"shot_fx") != null

const FcNewerApi := preload("fc_newer_api.gd")
## How many throwaway people the warm-up builds, so their art and materials are loaded before the first bot.
const PREWARM_FIGURES := 4
const DEATH_BURST_SCENE := "res://scenes/fx/death_burst.tscn"
## How long the prewarm's HEADSHOT tag stays drawn under the cover: a few frames, even on a slow web frame.
const HEADSHOT_WARM_SEC := 0.25
## Effects parked for other players' hands: one per seat of a full 16 v 16, and a charge ball for a squad's worth.
const FX_POOL_SHOTS := 32
const FX_POOL_CHARGES := 12
const FX_POOL_FLASH_FRAMES := 600
## False skips the weapon warm-up below (views, flashes, effect pool, drop bodies, kill screens; read at the first spawn): `--prewarm 0`.
static var prewarm_weapons_enabled := true
## `--cl_prewarm_defer 1` (launch argument; 0 or unset keeps the warm-up under the load cover): the weapon warm-up (phases 0 to 3) holds no
## "weapons" cover hold and runs in [constant REPOOL_PLAY_SLICE_MSEC] slices once the cover is open, so the map is playable ~10 s sooner and the
## ~830 MB of its draws and copies arrive after the first frame. A weapon, flash or drop met before its step is built on first use, as before the prewarm.
func _prewarm_deferred() -> bool:
	return FcFrameProbe.launch_value("cl_prewarm_defer") == "1"


## The slice of a frame one warm-up step may take: the gate's under the cover, [constant REPOOL_PLAY_SLICE_MSEC] in play (deferred warm-up).
func _warm_slice_msec() -> int:
	if gate == null:
		return 8
	if gate.is_open() and _warm_deferred:
		return REPOOL_PLAY_SLICE_MSEC
	return int(gate.call(&"slice_msec", 8)) if gate.has_method(&"slice_msec") else 8


## GameSpice Core's GSLoadProgress (API 57), loaded by path so the pack still compiles on a shell with an older core
## (requires.pins.json); null there, and the busy bar shows only the hold text.
const LOAD_PROGRESS_SCRIPT := "res://addons/gs_core/loading/gs_load_progress.gd"
## GSLoadProgress.WEAPONS: "Preparing weapons N of M".
const PROGRESS_WEAPONS := &"weapons"
static var _load_progress: Script = null
static var _load_progress_read := false


## GSLoadProgress where the core has it, else null; read once.
static func load_progress() -> Script:
	if not _load_progress_read:
		_load_progress_read = true
		_load_progress = load(LOAD_PROGRESS_SCRIPT) as Script if ResourceLoader.exists(LOAD_PROGRESS_SCRIPT) else null
	return _load_progress


## [param done] of [param total] for [param stage] on the busy bar and cover (nothing on an older core); a [param total] of 0 ends it.
static func report_progress(stage: StringName, done: int, total: int) -> void:
	var progress := load_progress()
	if progress != null:
		progress.call(&"report", stage, done, total)

## Builds the pool every remote hand takes its first shot, charge and flash from, [param budget_msec] a frame.
## True when it is full. The first shot of each of 24 bots built its own in the tick (345 ms in the owner's profile).
func _fill_fx_pool(budget_msec: float) -> bool:
	if fx_pool == null:
		fx_pool = AwFxPool.new()
		fx_pool.name = "FxPool"
		add_child(fx_pool)
	var full := fx_pool.fill(FX_POOL_SHOTS, FX_POOL_CHARGES, budget_msec)
	var _drawn := fx_pool.fill_flashes()
	return full

## Builds the spare models other players' hands take on an equip, one path a call while the slice lasts, the models read under the cover first
## (the ones deferred on the web are built when taken). True when every spare is stocked, or this shell's fc-weapons has no spares (before level 59).
func _stock_model_spares(slice_msec: int) -> bool:
	var spares: Script = FcNewerApi.script_of(&"AwModelSpares")
	if spares == null:
		return true
	var until := Time.get_ticks_msec() + slice_msec
	var next := int(_warm.get("spare_next", 0))
	var last := mini(_model_paths_cover, _model_paths.size())
	while next < last and Time.get_ticks_msec() < until:
		spares.call(&"stock", str(_model_paths[next]), 1)
		next += 1
	_warm.spare_next = next
	if next < last:
		return false
	FcLoadTimeline.mark("prewarm: %d spare weapon models for other players' hands" % int(spares.call(&"total")))
	return true


## One frame of the warm-up: weapon views, then the flash scenes, then one draw of every flash and
## the explosion in front of the camera (the first shot cost 375-420 ms, the first explosion 95).
func _prewarm_tick() -> void:
	var body: Variant = _warm.get("body")
	if not is_instance_valid(body) or body.camera == null:
		_prewarm_end()
		return
	var tick_start := Time.get_ticks_usec()
	var phase_now := int(_warm.phase)
	match phase_now:
		0:
			_prewarm_phase0(tick_start)
		1:
			_prewarm_phase1(body, tick_start)
		2:
			_prewarm_phase2(tick_start)
		3:
			_prewarm_phase3(tick_start)
		_:
			_warm.frames += 1
			# The shared flashes build a node a frame; a renderer that never finishes one must not hold the cover.
			var flashes_drawn: bool = fx_pool == null or fx_pool.flashes_ready() or int(_warm.frames) > FX_POOL_FLASH_FRAMES
			if _warm.frames >= 3 and GSWeaponMuzzle.warm_done() and flashes_drawn and not (_previews != null and _previews.is_warming()):
				_prewarm_end()
	# CPU time this phase spent in its own ticks (a slow frame with little of it is the renderer).
	_warm_work_usec[phase_now] = int(_warm_work_usec.get(phase_now, 0)) + Time.get_ticks_usec() - tick_start
	_report_warm()


## The warm-up's items done so far as [constant PROGRESS_WEAPONS] ("Preparing weapons N of M" on the busy bar and cover):
## the views, the phase 1 steps, the drop bodies and their looks, the kill screens and the figures, in the order they are built.
func _report_warm() -> void:
	if _warm.is_empty():
		return
	var arts: int = (_warm.arts as Array).size()
	var drops: int = int(_warm.get("drops_total", 0))
	var total: int = int(_warm.get("progress_total", 1))
	var done := 0
	match int(_warm.phase):
		0:
			done = int(_warm.next)
		1:
			done = arts + int(_warm.get("step", 0))
		2:
			done = arts + PHASE1_STEPS + int(_warm.get("drop_next", 0)) + int(_warm.get("look_next", 0)) + int(_warm.get("screens", 0))
		3:
			done = arts + PHASE1_STEPS + 2 * drops + KILL_SCREENS.size() + int(_warm.get("figures", 0))
		_:
			done = total - 1
	report_progress(PROGRESS_WEAPONS, done, total)

## Phase 3: the figures, the health bar and the hit sounds.
func _prewarm_phase3(tick_start: int) -> void:
	# What the first bot, the first hit and the first kill would otherwise load mid-match:
	# a few people's figures (rig, art, materials), the health bar's mesh and the hit sounds.
	FcPlayer.warm_health_tag()
	var slice_end := Time.get_ticks_msec() + _warm_slice_msec()
	while int(_warm.get("figures", 0)) < PREWARM_FIGURES and Time.get_ticks_msec() < slice_end:
		var figure_began := Time.get_ticks_usec()
		var key := StringName("prewarm-%d" % int(_warm.get("figures", 0)))
		var host := Node3D.new()
		add_child(host)
		var person := GSHumanoidFigure.new()
		host.add_child(person)
		person.build(FcAvatars.look_of(FcAvatars.stock_avatar(key), key), 1.8)
		# The skin arrays a death reads, read now so the first death per model is not the one that pays (8.1 to 2.6 ms).
		GSSkinSurfaces.warm(person)
		# Drawn, not only built: the first bot's and the first killer's skins compiled on first sight.
		gate.warm_up(GSRenderWarmup.collect(person))
		host.queue_free()
		_step_mark("figure %d" % int(_warm.get("figures", 0)), figure_began)
		_warm.figures = int(_warm.get("figures", 0)) + 1
	if int(_warm.get("figures", 0)) >= PREWARM_FIGURES:
		_warm.phase = 4
		FcLoadTimeline.mark("prewarm 3 done: figures, own work %d ms" % (int(_warm_work_usec.get(3, 0) + Time.get_ticks_usec() - tick_start) / 1000))


## Phase 2: weapon drop bodies, their shaders, the kill screens, the effect pool.
func _prewarm_phase2(tick_start: int) -> void:
	# Drop bodies for the first throw (a death drops one), a slice a frame like the views.
	var ids: Array = _warm.get("drop_ids", FcWeaponDropWiring.prewarm_ids())
	_warm.drop_ids = ids
	var slice := _warm_slice_msec()
	var drops_until := Time.get_ticks_msec() + slice
	_warm.drop_next = FcWeaponDropWiring.prewarm_step(game, ids, int(_warm.get("drop_next", 0)), drops_until)
	# Their shaders too: a parked body is outside the tree and a carried weapon is built at its carrier's
	# spawn, so the cover drew neither (first drop 163 ms, first held weapon 360 ms in the owner's profile).
	if _warm.drop_next >= ids.size() and int(_warm.get("look_next", 0)) < ids.size():
		var looks: Array = []
		if int(_warm.get("look_next", 0)) == 0 and game.drops != null:
			# A kill's points and health pack: parked and drawn once here (cl_drop_pool), not built on every kill.
			game.drops.warm_spares(looks)
		_warm.look_next = FcWeaponDropWiring.warm_looks(ids, int(_warm.get("look_next", 0)), drops_until, looks)
		gate.warm_up(looks)
	elif _warm.drop_next >= ids.size() and int(_warm.get("screens", 0)) < KILL_SCREENS.size():
		# The killer's screen: view models holding the starting weapons, arms, flash pool, crosshair. A slice a frame:
		# the whole of screen 0 in one frame was 1416 ms on staging02.
		var screen_began := Time.get_ticks_usec()
		if _warm_kill_screen(int(_warm.get("screens", 0)), drops_until):
			_warm.screens = int(_warm.get("screens", 0)) + 1
		_step_mark("kill screen %d" % int(_warm.get("screens", 0)), screen_began)
	elif _warm.drop_next >= ids.size() and _warm_kill_meshes(drops_until):
		pass
	elif _warm.drop_next >= ids.size() and not _stock_model_spares(slice):
		pass
	elif _warm.drop_next >= ids.size() and not _fill_fx_pool(float(slice)):
		pass
	elif _warm.drop_next >= ids.size():
		FcLoadTimeline.mark("prewarm: fx pool holds %d shot effects, %d charge balls, %d flashes" % [fx_pool.spare_shots(), fx_pool.spare_charges(), fx_pool.flash_count()])
		_warm.phase = 3
		FcLoadTimeline.mark("prewarm 2 done: weapon drop bodies, own work %d ms" % (int(_warm_work_usec.get(2, 0) + Time.get_ticks_usec() - tick_start) / 1000))


## Phase 1: the muzzle flash scenes, the shot pools, the first explosion.
func _prewarm_phase1(body: Variant, tick_start: int) -> void:
	# Items while the slice lasts: built together these were one 410-650 ms frame on staging02, one a frame 14 frames.
	var items_until := Time.get_ticks_msec() + _warm_slice_msec()
	while int(_warm.get("step", 0)) < PHASE1_STEPS and Time.get_ticks_msec() < items_until:
		if not _prewarm_one_step(body, int(_warm.get("step", 0))):
			break
		_warm.step = int(_warm.get("step", 0)) + 1
	if int(_warm.get("step", 0)) >= PHASE1_STEPS:
		_warm.phase = 2
		FcLoadTimeline.mark("prewarm 1 done: flash scenes, muzzle pools, explosion, own work %d ms" % (int(_warm_work_usec.get(1, 0) + Time.get_ticks_usec() - tick_start) / 1000))


## Phase 0: the view models of every weapon art (the carried ones where [method _defers_views]), a slice a frame.
func _prewarm_phase0(tick_start: int) -> void:
	var arts: Array = _warm.arts
	var until := Time.get_ticks_msec() + _warm_slice_msec()
	# As many stages a frame as fit the slice: one a frame was ~250 frames for 27 weapons, most stages well under the
	# slice, and every load frame also runs the match's ticks (11.6 s of a 21 s cover on staging02).
	while _warm.next < arts.size() and Time.get_ticks_msec() < until:
		if not is_instance_valid(_warm.spare):
			break
		_view_step(_warm)
	if _warm.next >= arts.size() or not is_instance_valid(_warm.spare):
		if is_instance_valid(_warm.spare):
			(_warm.spare as Node).queue_free()
		_warm.erase("spare")
		var drawn := AwViewModel.prepared_materials()
		gate.warm_up(drawn)
		gate.warm_up(AwShotFx.warm())
		if not _late_views.is_empty():
			for material: Variant in drawn:
				_late_views.drawn[material] = true
		_warm.phase = 1
		FcLoadTimeline.mark("prewarm 0 done: view models of %d arts, own work %d ms" % [arts.size(), int(_warm_work_usec.get(0, 0) + Time.get_ticks_usec() - tick_start) / 1000])

## One stage of one weapon's view on [code]w.spare[/code] ([code]w.arts[w.next][/code]), moving [code]w.next[/code] on when it is built.
## One weapon's equip split into stages: a cold sight fit, cuts and red dot are 220-440 ms in one go.
func _view_step(w: Dictionary) -> void:
	var spare := w.spare as AwViewModel
	var arts: Array = w.arts
	var step_began := Time.get_ticks_usec()
	var stepping := bool(w.get("stepping", false))
	if not stepping and _views_done.has((arts[int(w.next)] as AwWeaponVisual).id):
		w.next = int(w.next) + 1
		return
	var stage_now := int(w.get("stage", 0)) if stepping else 0
	w.stage = stage_now + 1
	var step_of := "view %d stage %d" % [int(w.next), stage_now]
	if stepping:
		if not spare.prewarm_step():
			w.stepping = false
			_views_done[(arts[int(w.next)] as AwWeaponVisual).id] = true
			w.next = int(w.next) + 1
	else:
		w.stepping = spare.prewarm_begin(arts[int(w.next)] as AwWeaponVisual)
		if not w.stepping:
			_views_done[(arts[int(w.next)] as AwWeaponVisual).id] = true
			w.next = int(w.next) + 1
	_step_mark(step_of, step_began)

## True: a web client builds under the cover only the views of the weapons the local player carries (and the default loadout's), and every other weapon's after the cover drops, a stage at a time in quick frames ([method _late_views_tick]).
## All 27 under the cover were 14-20 s of a 36-62 s web load on staging02, each frame a stage of 60-400 ms plus the match's ticks. False: the web builds them all there too.
static var defer_views_on_web := true

## Whether this client builds only the carried weapons' views under the cover and the rest after it ([member defer_views_on_web]
## on the web). A desktop client does too since fc-load-2: all 27 under the cover were ~10.8 s of the ~17 s to the gate on staging
## (218 frames, 4.35 s of own work). `cl_defer_views 0` (launch argument) builds them all under the cover, as before. Headless draws nothing.
func _defers_views() -> bool:
	if GSPlatform.is_web():
		return defer_views_on_web
	return not GSPlatform.is_headless() and FcFrameProbe.launch_value("cl_defer_views") != "0"

## The arts whose views are built under the cover: all of them, or on the web those of [method _cover_weapon_ids], the rest set aside in [member _late_views]. Never empty while there are any: the first view also warms the reload parts.
func _cover_arts(body: FcPlayer) -> Array:
	var arts: Array = AwWeaponArtTable.table().values()
	_late_views = {}
	_views_done = {}
	if not _defers_views():
		return arts
	var wanted := _cover_weapon_ids(body, false)
	var now: Array = []
	var late: Array = []
	for art: Variant in arts:
		if art is AwWeaponVisual and wanted.has((art as AwWeaponVisual).id):
			now.append(art)
		else:
			late.append(art)
	if now.is_empty() and not late.is_empty():
		now.append(late.pop_front())
	if not late.is_empty():
		_late_views = {"arts": late, "next": 0, "drawn": {}, "gap": 0, "began": 0}
	return now

## After the cover drops, the views [method _cover_arts] set aside, built while the player is dead or spectating: one stage in a quick frame, the kill view's hold of each, then their new materials drawn once on tiny quads before the
## camera in use, a few ms a frame. Waits while a cover is up (a map change), there is no camera or the player plays; a weapon picked up before is built when it is equipped, as before the prewarm.
func _late_views_tick() -> void:
	if _late_views.is_empty():
		_late_views_end()
		return
	if _late_groups_pending():
		return
	var cam: Camera3D = player.camera if is_instance_valid(player) else null
	if gate == null or not gate.is_open() or cam == null or view_model == null:
		return
	if int(_late_views.began) == 0:
		_late_views.began = Time.get_ticks_usec()
		FcLoadTimeline.mark("late views: %d weapons to build" % (_late_views.arts as Array).size())
	if not player_away():
		return
	_late_views.gap = int(_late_views.gap) + 1
	if int(_late_views.gap) < LATE_VIEW_GAP or get_process_delta_time() * 1000.0 > LATE_VIEW_QUICK_MSEC:
		return
	_late_views.gap = 0
	if int(_late_views.next) < (_late_views.arts as Array).size():
		if not is_instance_valid(_late_views.get("spare")) or (_late_views.spare as Node).get_parent() != cam:
			if is_instance_valid(_late_views.get("spare")):
				(_late_views.spare as Node).queue_free()
			_late_views.stepping = false
			_late_views.spare = _spare_view(cam)
			if _spare_apart():
				return
		var work := Time.get_ticks_usec()
		_view_step(_late_views)
		_late_views.work = int(_late_views.get("work", 0)) + Time.get_ticks_usec() - work
		return
	if not _late_views.has("kill_ids"):
		_late_views.kill_ids = late_kill_ids(_late_views.arts, _late_views.get("kill_held", []))
	var kill_ids: Array = _late_views.kill_ids
	var screen := get_node_or_null(KILL_SCREENS[0])
	if screen != null and screen.has_method(&"warm_meshes") and int(_late_views.get("kill_next", 0)) < kill_ids.size():
		var work := Time.get_ticks_usec()
		var at := int(_late_views.get("kill_next", 0))
		_late_views.kill_next = maxi(at + 1, int(screen.call(&"warm_meshes", kill_ids, at, Time.get_ticks_msec())))
		_late_views.work = int(_late_views.get("work", 0)) + Time.get_ticks_usec() - work
		return
	var items: Array = []
	for material: Variant in AwViewModel.prepared_materials():
		if not (_late_views.drawn as Dictionary).has(material):
			items.append(material)
	var warm := GSRenderWarmup.new()
	warm.name = "LateViewWarmup"
	warm.budget_msec = 8.0
	warm.add_items(items)
	var seen := get_viewport().get_camera_3d()
	(seen if seen != null else cam).add_child(warm)
	warm.start()
	var built := {"weapons": (_late_views.arts as Array).size(), "ms": (Time.get_ticks_usec() - int(_late_views.began)) / 1000,
		"own_work_ms": int(_late_views.get("work", 0)) / 1000, "new_materials": items.size()}
	FcLoadTimeline.mark("late views built", built)
	GSLog.info("arena.load", "late weapon views built", built)
	_late_views_end()

## With deferred views ([method _defers_views]). The views of the weapons the local player carries, built in play too: the cover ran before the loadout was
## rolled, so a carried weapon outside the default loadout would otherwise build its whole view (1.3 s) on its first equip.
## Checks the arsenal every [constant CARRIED_CHECK_FRAMES] frames; builds one stage a quick frame, on a spare view of its own.
const CARRIED_CHECK_FRAMES := 10
func _carried_tick() -> void:
	if _late_views.is_empty() and _carried.is_empty() and _carried_idle():
		if get_tree().process_frame.is_connected(_carried_tick):
			get_tree().process_frame.disconnect(_carried_tick)
		return
	var cam: Camera3D = player.camera if is_instance_valid(player) else null
	if gate == null or not gate.is_open() or cam == null or view_model == null or not _warm.is_empty():
		return
	if _carried.is_empty():
		_carried_frames += 1
		if _carried_frames < CARRIED_CHECK_FRAMES:
			return
		_carried_frames = 0
		var arts := _carried_arts()
		if arts.is_empty():
			return
		_carried = {"arts": arts, "next": 0, "gap": 0, "stepping": false, "spare": null, "began": Time.get_ticks_usec()}
	if get_process_delta_time() * 1000.0 > LATE_VIEW_QUICK_MSEC and not player_away():
		return
	if not is_instance_valid(_carried.spare) or (_carried.spare as Node).get_parent() != cam:
		if is_instance_valid(_carried.spare):
			(_carried.spare as Node).queue_free()
		_carried.stepping = false
		_carried.spare = _spare_view(cam)
		if _spare_apart():
			return
	_view_step(_carried)
	if int(_carried.next) >= (_carried.arts as Array).size():
		var items: Array = []
		for material: Variant in AwViewModel.prepared_materials():
			if not (_late_views.get("drawn", {}) as Dictionary).has(material):
				items.append(material)
		if not items.is_empty():
			var warm := GSRenderWarmup.new()
			warm.name = "CarriedViewWarmup"
			warm.budget_msec = 4.0
			warm.add_items(items)
			cam.add_child(warm)
			warm.start()
		FcLoadTimeline.mark("carried views built", {"weapons": (_carried.arts as Array).size(), "ms": (Time.get_ticks_usec() - int(_carried.began)) / 1000})
		(_carried.spare as Node).queue_free()
		_carried = {}

## `cl_spare_apart 0` (launch argument; default on): the spare view's own build (a view model and its arms, 26 to 30 ms on staging) takes its frame alone,
## the first weapon stage following on the next, rather than both in one frame (the 99 ms hitch at 4 s of a bot match).
func _spare_apart() -> bool:
	return FcFrameProbe.launch_value("cl_spare_apart") != "0"

## Whether the carried check has nothing to watch for: this client builds every view under the cover.
func _carried_idle() -> bool:
	return not _defers_views()

## The arts of the carried weapons that have no view built yet, in slot order.
func _carried_arts() -> Array:
	var out: Array = []
	if not is_instance_valid(player) or player.arsenal == null:
		return out
	var arsenal: Variant = player.arsenal
	for slot: int in arsenal.slots():
		var held: Variant = arsenal.slot_at(slot)
		if held == null or _views_done.has(held.id()):
			continue
		var art: Variant = AwWeaponArtTable.table().get(held.id(), null)
		if art is AwWeaponVisual:
			out.append(art)
	return out

## The weapon ids of [param arts] (weapon visuals).
static func _late_ids(arts: Array) -> Array:
	var ids: Array = []
	for art: Variant in arts:
		ids.append(art.id)
	return ids

func _late_views_end() -> void:
	if get_tree().process_frame.is_connected(_late_views_tick):
		get_tree().process_frame.disconnect(_late_views_tick)
	if is_instance_valid(_late_views.get("spare")):
		(_late_views.spare as Node).queue_free()
	_late_views = {}

## A hidden view model like the player's, under [param cam], to build weapon views on.
func _spare_view(cam: Camera3D) -> AwViewModel:
	var spare := AwViewModel.new()
	spare.name = "WeaponPrewarm"
	spare.feel_rules = view_model.feel_rules
	spare.ads_rules = view_model.ads_rules
	spare.feel = view_model.feel
	spare.view_layer = view_model.view_layer
	spare.hands_depth_comp = view_model.hands_depth_comp
	spare.finish_materials = view_model.finish_materials
	spare.finish_metal = view_model.finish_metal
	spare.finish_metal_roughness = view_model.finish_metal_roughness
	spare.finish_polymer_roughness = view_model.finish_polymer_roughness
	spare.finish_wood_roughness = view_model.finish_wood_roughness
	spare.finish_lift = view_model.finish_lift
	spare.visible = false
	cam.add_child(spare)
	return spare


## The muzzle pools phase 1 builds, one size and view a frame.
const MUZZLE_CATEGORIES: Array[String] = ["pistol", "smg", "rifle", "shotgun"]
## Phase 1's items: the flash scenes, a muzzle pool per category and view, the layered shot, the launcher round, a ragdoll, two effects.
const PHASE1_STEPS := 2 + 8 + 4
## A single warm-up item over this is stamped on the load timeline, so a slow frame names its cause.
const STEP_MARK_MSEC := 50

## Phase 1 item [param step]. False while it is still waiting (the flash scenes pin over several frames).
func _prewarm_one_step(body: Variant, step: int) -> bool:
	var began := Time.get_ticks_usec()
	var what := ""
	var host: Node = player.weapons.call(&"shot_fx") if weapon_draws_shots() else self
	if step == 0:
		what = "flash scenes"
		if GSMuzzleFlash.available() and not (_take_flash_scenes() and GSMuzzleFlash.pin_scenes(8) and _warm_flash_materials(body)):
			_step_mark(what, began)
			return false
	elif step == 1:
		what = "flash draw"
		var rig: Node3D = GSMuzzleFlash.prewarm(body.camera)
		if rig != null:
			rig.position = Vector3(0.0, 0.0, -1.5)
		_warm.rig = rig
	elif step < 10:
		# One pool per size and view, built a node a frame, for the first real shot to take.
		var category := MUZZLE_CATEGORIES[(step - 2) / 2]
		var fp := (step - 2) % 2 == 0
		what = "muzzle %s %s" % [category, "view" if fp else "world"]
		GSWeaponMuzzle.warm(host, category, null, fp)
	elif step == 10:
		# The first layered shot builds gs-audio's manager, room and player (65 ms on the first knife swing): now, under the cover.
		what = "layered shot"
		if host != self and host.has_method(&"prewarm_layers"):
			var _layered: Variant = host.call(&"prewarm_layers")
	elif step == 11:
		# The launcher's round: its glowing sphere compiled on the first launcher shot.
		what = "launcher round"
		if projectile_view != null:
			gate.warm_up(projectile_view.warm())
	elif step == 12:
		# The first death builds bodies, joints and shapes the physics server has never made (32 ms in a web build): make and drop one now.
		what = "ragdoll"
		if ragdolls != null:
			ragdolls.prewarm()
	else:
		what = "explosion, impact spark, death burst, hurt flash, headshot tag"
		if presentation != null and presentation.fx != null:
			var cam: Transform3D = body.camera.global_transform
			var at := Transform3D(Basis.IDENTITY, cam.origin - cam.basis.z * 6.0)
			# The first death and the first stomp compiled their effects mid-match (death frame 1.1-1.35 s on staging02).
			presentation.fx.warm([FcPresentation.EXPLOSION, &"impact_spark", &"death_burst", &"stomp_puff"], at)
			# The first holes of a round come from gs-fx's decal pool, not an instantiate per shot (gs-fx 15).
			if presentation.fx.has_method(&"prefill"):
				presentation.fx.call(&"prefill", &"bullet_hole")
		# The burst's mist and drops drawn whatever the quality gate lets spawn, and the hurt overlay's shader.
		var burst: PackedScene = load(preload("fc_paths.gd").rebase(DEATH_BURST_SCENE)) if ResourceLoader.exists(preload("fc_paths.gd").rebase(DEATH_BURST_SCENE)) else null
		if burst != null:
			var made := burst.instantiate()
			gate.warm_up(GSRenderWarmup.collect(made))
			made.free()
		if hud != null and hud.has_method(&"warm_hurt"):
			hud.call(&"warm_hurt")
		# cl_trail_share: a thrown knife's streak and glint (its first flight compiled them, 113 ms).
		gate.warm_up(preload("fc_knife_trail.gd").warm_items())
		# cl_scope_prewarm: one live lens drawn through this camera, so the lens's own pass (MSAA, its environment, the disc's
		# shader) compiles now, not on the first raised scope (ScopeHousing/ScopeGlass/Lens, 103 ms).
		if preload("fc_hitch_cvars.gd").scope_prewarm:
			_prime_lens(body.camera)
		# cl_drop_warm: the collected warm-up draws a drop's materials on a tiny quad, not in the lit, fogged pass a lying weapon is drawn in;
		# the first battle_rifle drop still compiled 9 shaders (Drop108/Holder/battle_rifle, 71 ms). Every look drawn for real once here.
		if preload("fc_hitch_cvars.gd").drop_warm:
			_prime_drops(body.camera)
		# The first headshot's tag compiled its shader and rasterized its outlined glyphs mid-match. Drawn
		# for real (not collected) six metres ahead under the cover, then dropped.
		var tag := headshot_tag()
		body.camera.add_child(tag)
		tag.position = Vector3(0.0, 0.0, -6.0)
		get_tree().create_timer(HEADSHOT_WARM_SEC).timeout.connect(tag.queue_free)
	_step_mark(what, began)
	return true

## Builds a scope lens for the first scoped weapon, draws it once ahead of [param camera] and drops it (null headless: nothing to draw).
func _prime_lens(camera: Camera3D) -> void:
	var table := AwWeaponArtTable.table()
	for id: Variant in table.keys():
		var art: Variant = table[id]
		if not (art is AwWeaponVisual and (art as AwWeaponVisual).aim_scoped):
			continue
		var glass: Node3D = AwViewModel.ScopeGlass.build((art as AwWeaponVisual).scope_style, 0)
		if glass == null:
			return
		camera.add_child(glass)
		glass.position = Vector3(0.0, 0.0, -1.5)
		AwViewModel.ScopeGlass.prime(glass, camera)
		get_tree().create_timer(HEADSHOT_WARM_SEC).timeout.connect(glass.queue_free)
		return

## Draws every weapon's drop look and a kill's pickups once, side by side six metres ahead of [param camera], then drops them.
func _prime_drops(camera: Camera3D) -> void:
	var row := Node3D.new()
	camera.add_child(row)
	row.position = Vector3(0.0, 0.0, -6.0)
	var looks: Array[Node3D] = []
	for id: Variant in FcWeaponDropWiring.prewarm_ids():
		var model := FcWeaponDropWiring.look(StringName(str(id)))
		if model != null:
			looks.append(model)
	if game != null and game.drops != null:
		looks.append_array(game.drops.warm_samples())
	var step := 0.2
	for i in looks.size():
		row.add_child(looks[i])
		looks[i].position = Vector3((float(i) - float(looks.size() - 1) * 0.5) * step, 0.0, 0.0)
	get_tree().create_timer(HEADSHOT_WARM_SEC).timeout.connect(row.queue_free)

## Every muzzle flash scene's path, as [method GSMuzzleFlash.pin_scenes] loads them.
static func _flash_scene_paths() -> Array[String]:
	var out: Array[String] = []
	for s: int in GSMuzzleFlash.FOLDERS:
		for v in range(1, GSMuzzleFlash.VARIANTS + 1):
			out.append("%s%s%02d.tscn" % [GSMuzzleFlash.ROOT, GSMuzzleFlash.FOLDERS[s], v])
	return out

## Starts reading the flash scenes on the loader's threads while phase 0 runs: read inline,
## one scene was a 205 ms frame on staging02.
func _request_flash_scenes() -> void:
	# No loader threads (the web build): a request reads inline, every scene in this one frame. Left to
	# GSMuzzleFlash.pin_scenes instead, which reads them a slice at a time.
	if not GSMuzzleFlash.available() or not loader_threads_usable():
		return
	var asked: Array[String] = []
	for path in _flash_scene_paths():
		if ResourceLoader.exists(path) and ResourceLoader.load_threaded_request(path) == OK:
			asked.append(path)
	_warm.flash_asked = asked

## Takes the flash scenes the loader has read, false while one is still reading. Held in
## [member _warm] until the flash's own pin loads them again from the cache.
func _take_flash_scenes() -> bool:
	var asked: Array = _warm.get("flash_asked", [])
	for path: Variant in asked:
		if ResourceLoader.load_threaded_get_status(str(path)) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
	var landed: Array = _warm.get("flash_landed", [])
	for path: Variant in asked:
		landed.append(ResourceLoader.load_threaded_get(str(path)))
	_warm.flash_landed = landed
	_warm.flash_asked = []
	return true

## Draws every flash scene's materials on tiny quads, rounds sized to the gate's warm budget, and true once done: drawn first as four whole flashes, their compiles were 200-540 ms frames.
## Done means its [signal GSRenderWarmup.finished], not merely gone: freed with the first body's camera it had drawn 1 of 13 items and the rest compiled on the first shots.
func _warm_flash_materials(body: Variant) -> bool:
	if _warm.has("flash_warm"):
		return bool((_warm.flash_done as Array)[0])
	var items: Array = []
	for path in _flash_scene_paths():
		var scene := load(path) as PackedScene  # pinned: a cache hit
		if scene != null:
			var node := scene.instantiate()
			var _found := GSRenderWarmup.collect(node, items)
			node.free()
	_warm.flash_landed = []
	var warm := GSRenderWarmup.new()
	warm.name = "FlashWarmup"
	warm.budget_msec = float(gate.get(&"warm_budget_msec")) if &"warm_budget_msec" in gate else 100.0
	warm.process_mode = Node.PROCESS_MODE_ALWAYS
	warm.follow_camera = true
	warm.add_items(items)
	# A one-slot array, not a bool: the handler below writes into it (a bound scalar would be a copy).
	var done: Array = [false]
	warm.finished.connect(func(_count: int) -> void: done[0] = true, CONNECT_ONE_SHOT)
	_warm.flash_warm = warm
	_warm.flash_done = done
	add_child(warm)
	warm.start()
	FcLoadTimeline.mark("prewarm: drawing %d flash materials and meshes" % warm.item_count())
	return false

## Stamps warm-up item [param what] when its own work since [param began_usec] passed [constant STEP_MARK_MSEC].
func _step_mark(what: String, began_usec: int) -> void:
	var msec := (Time.get_ticks_usec() - began_usec) / 1000
	if msec >= STEP_MARK_MSEC:
		FcLoadTimeline.mark("prewarm step %s: %d ms" % [what, msec])

## The two screens that draw a killer's view: the kill view's and the final killcam's.
const KILL_SCREENS: Array[String] = ["KillViewScreen", "KillcamScreen"]

## Builds kill screen [param index]'s parked nodes until [param until_msec], at least one view model a call, and hands
## their meshes and materials to the cover once all are built: true then.
func _warm_kill_screen(index: int, until_msec: int) -> bool:
	var screen := get_node_or_null(KILL_SCREENS[index])
	if screen != null and screen.has_method(&"warm_rigs"):
		var weapons: Array = _warm.get("screen_ids", [])
		if int(_warm.get("screen_next", 0)) == 0:
			weapons = _kill_screen_weapons(index)
			_warm.screen_ids = weapons
		_warm.screen_next = int(screen.call(&"warm_rigs", weapons, int(_warm.get("screen_next", 0)), until_msec))
		if int(_warm.screen_next) < weapons.size():
			return false
		_warm.screen_next = 0
		gate.warm_up(screen.call(&"warm_collect"))
	if index == 0 and killcam_shots != null:
		gate.warm_up(killcam_shots.warm())
	return true

## The weapons kill screen [param index] parks a view model for.
func _kill_screen_weapons(index: int) -> Array:
	# Every starting weapon for the kill view (most kills); the final killcam plays once a match, the primary does.
	var weapons: Array = FcContent.default_loadout()
	if index > 0:
		weapons = [FcContent.Roles.resolve(&"primary")]
	elif preload("fc_hitch_cvars.gd").killview_cache:
		# cl_killview_cache: the starting guns, then (cl_scope_prewarm) the scoped ones, so their lens, housing and glass are
		# among the parked (a first scoped kill view built them inside the frame: 103 ms in the owner's profile). The other
		# guns are parked as players carry them (KillPovView.warm_held), not all at load (+247 MB, 1.2 s on dm_pit).
		if preload("fc_hitch_cvars.gd").scope_prewarm:
			weapons = weapons.duplicate()
			var table := AwWeaponArtTable.table()
			for id: Variant in table.keys():
				var art: Variant = table[id]
				if art is AwWeaponVisual and (art as AwWeaponVisual).aim_scoped and not weapons.has(id):
					weapons.append(id)
	return weapons

## The weapons the kill view holds under the cover: every one in the art table, or, with late views and
## [code]cl_killview_warm_all 0[/code], only the cover's ([param cover_arts]; the late tick holds the rest after their views).
static func kill_mesh_ids(cover_arts: Array, no_late_views: bool, warm_all: bool) -> Array:
	if no_late_views or warm_all:
		return AwWeaponArtTable.table().keys()
	return _late_ids(cover_arts)

## The late views' weapons the kill view has not held yet ([param held]: the ones the cover held).
static func late_kill_ids(late_arts: Array, held: Array) -> Array:
	var ids: Array = []
	for id: Variant in _late_ids(late_arts):
		if not held.has(id):
			ids.append(id)
	return ids

## Holds every weapon once on the kill view's own kind of view model, a slice a frame: true while there is more.
func _warm_kill_meshes(until_msec: int) -> bool:
	var screen := get_node_or_null(KILL_SCREENS[0])
	var arts: Array = _warm.get("kill_ids", kill_mesh_ids(_warm.get("arts", []), _late_views.is_empty(), preload("fc_hitch_cvars.gd").killview_warm_all))
	_warm.kill_ids = arts
	var at := int(_warm.get("kill_next", 0))
	if screen == null or not screen.has_method(&"warm_meshes") or at >= arts.size():
		return false
	var began := Time.get_ticks_usec()
	_warm.kill_next = int(screen.call(&"warm_meshes", arts, at, until_msec))
	_warm.kill_usec = int(_warm.get("kill_usec", 0)) + Time.get_ticks_usec() - began
	if int(_warm.kill_next) >= arts.size():
		if not _late_views.is_empty():
			_late_views.kill_held = arts
		FcLoadTimeline.mark("prewarm: kill view held %d weapons, own work %d ms" % [arts.size(), int(_warm.kill_usec) / 1000])
	return true

## Slice of a frame the parked-again refill takes once the cover is up (see [method _repool_drops]).
const REPOOL_PLAY_SLICE_MSEC := 3

## Parks the drop bodies again after the game was rebuilt (a map or mode change frees the drop layer and its
## parked bodies with it, and the warm-up above runs once): under the new map's cover, a slice a frame.
func _repool_drops() -> void:
	if GSPlatform.is_headless() or gate == null or _repool_next >= 0:
		return
	# The old map's hands took their effects with them: top the pool up as well as the drop layer.
	var fx_short := fx_pool != null and (fx_pool.spare_shots() < FX_POOL_SHOTS or fx_pool.spare_charges() < FX_POOL_CHARGES)
	if not FcWeaponDropWiring.needs_pool(game) and not fx_short:
		return
	_repool_next = 0
	# No hold: the first prewarm already showed "Preparing weapons" once. The refill runs in slices beside the map hold under the cover
	# and, if that lifts first, in 3 ms slices in play; a drop made before it ends is built on demand, as before the pool existed.
	get_tree().process_frame.connect(_repool_tick)

func _repool_tick() -> void:
	var ids := FcWeaponDropWiring.prewarm_ids()
	var slice := int(gate.call(&"slice_msec", 8)) if gate != null and gate.has_method(&"slice_msec") else 8
	if gate != null and gate.is_open():
		slice = REPOOL_PLAY_SLICE_MSEC
	if FcWeaponDropWiring.needs_pool(game):
		_repool_next = FcWeaponDropWiring.prewarm_step(game, ids, _repool_next, Time.get_ticks_msec() + slice)
		if _repool_next < ids.size():
			return
	if fx_pool != null and not fx_pool.fill(FX_POOL_SHOTS, FX_POOL_CHARGES, float(slice)):
		return
	_repool_next = -1
	get_tree().process_frame.disconnect(_repool_tick)
	FcLoadTimeline.mark("drop bodies parked again for the new map")

func _prewarm_end() -> void:
	if get_tree().process_frame.is_connected(_prewarm_tick):
		get_tree().process_frame.disconnect(_prewarm_tick)
	if is_instance_valid(_warm.get("spare")):
		(_warm.spare as Node).queue_free()
	if is_instance_valid(_warm.get("rig")):
		(_warm.rig as Node).queue_free()
	# An unfinished flash warm-up is left to finish, following whichever camera comes next (GSRenderWarmup.follow_camera).
	# An end before phase 1 (the body went) takes what the loader still holds, or those scenes outlive the run.
	for path: Variant in _warm.get("flash_asked", []):
		var _dropped := ResourceLoader.load_threaded_get(str(path))
	_warm = {}
	report_progress(PROGRESS_WEAPONS, 0, 0)
	# Draw the (hidden) loadout screen on the solo offer, so the first B finds the cards made; a gs-menu without it just draws on B.
	if loadout_menu != null and loadout_menu.has_method(&"prepare"):
		var began := Time.get_ticks_usec()
		var _drawn: Variant = loadout_menu.call(&"prepare")
		FcLoadTimeline.mark("prewarm: loadout screen drawn hidden, %d ms" % ((Time.get_ticks_usec() - began) / 1000))
	if _model_paths_next < 0 or _model_paths_next >= _model_paths_cover:
		_warm_previews()
	FcLoadTimeline.mark("prewarm end")
	if gate != null and not _warm_deferred:
		gate.release(&"weapons")
	if not _late_views.is_empty() and not get_tree().process_frame.is_connected(_late_views_tick):
		get_tree().process_frame.connect(_late_views_tick)
	if not _carried_idle() and not get_tree().process_frame.is_connected(_carried_tick):
		get_tree().process_frame.connect(_carried_tick)

## Builds every weapon's first-person view once on a spare view model, under the loading cover.
func _prewarm_weapons(body: FcPlayer) -> void:
	# cl_equip_reuse: the shared store of built weapons is capped by the art table (unbounded off), headless too.
	preload("fc_hitch_cvars.gd").apply_store_cap()
	# Headless draws nothing, so the spare views only add nodes, memory and frames (perf smoke).
	_warm_deferred = _prewarm_deferred()
	if not prewarm_weapons_enabled or GSPlatform.is_headless() or gate == null or (gate.is_open() and not _warm_deferred) or body == null or body.camera == null or view_model == null:
		return
	var spare := _spare_view(body.camera)
	if not _warm_deferred:
		gate.hold(&"weapons", "Preparing weapons")
	_prewarm_sounds()
	# The loadout menu's weapon pictures, one a frame beside the view models below (they wait on the renderer, this on a frame each), so B finds them drawn.
	if loadout_menu != null:
		_previews_wait = true
		if not _previews_after_reads():
			_warm_previews()
	_warm = {"body": body, "spare": spare, "arts": _cover_arts(body), "next": 0, "phase": 0, "frames": 0, "rig": null}
	# The bar's total: views, phase 1 steps, drop bodies and their looks, kill screens, figures, and the last flash frames as one.
	_warm.drops_total = FcWeaponDropWiring.prewarm_ids().size()
	_warm.progress_total = (_warm.arts as Array).size() + PHASE1_STEPS + 2 * int(_warm.drops_total) + KILL_SCREENS.size() + PREWARM_FIGURES + 1
	_report_warm()
	_request_flash_scenes()
	# A tick on process_frame, not an await: a coroutine resumed after this client was freed is an
	# engine error, while a connection to a method dies with the object.
	get_tree().process_frame.connect(_prewarm_tick)
