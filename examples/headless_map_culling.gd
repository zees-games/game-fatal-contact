extends GSGameCheckSuite

const FcMap := preload("../maps/fc_map.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcRenderCvars := preload("../game/fc_render_cvars.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcProfilerContext := preload("../game/fc_profiler_context.gd")

## Converted maps' culling (gs-map's GSMapVisibility): the PVS hides part of an enclosed map, and r_vis_mode turns it off and on.
## Headless has no culling node, so one is built by hand (run_headless); a map that is not linked is skipped with a message.
## GPU draw counts: tools/perf_bench.gd `--vis-mode off` against the default, `--ablate rstate`.

const MAPS: Array[StringName] = [&"omaha-v2", &"cp-orange-x3"]
## Spawns sampled per map: enough to show the PVS hides something from the usual camera spots.
const SPAWNS := 16
## Maps whose PVS must hide something. Not omaha-v2: an open beach, its median cluster sees 98.7% of the others
## (cp-orange-x3: 27.8%), so there only the data and the switch are checked.
const PVS_HIDES: Array[StringName] = [&"cp-orange-x3"]


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("FC — converted map culling: PVS and occluders on, r_vis_mode switches them")
	_default_launch()
	var tried := 0
	for id in MAPS:
		if not FcImportedMaps.has(id):
			print("no %s linked — skipped" % id)
			continue
		if await _map(id):
			tried += 1
	FcRenderCvars.vis_mode = "both"
	_check(tried > 0, "at least one map was checked")
	_report(-1)


## No cvar is set and the settings file is one saved before, with a stray r_vis_mode in it: r_vis_mode stays both.
func _default_launch() -> void:
	FcPresentation.use_scratch_settings("map_culling")
	var saved := FcPresentation.new()
	add_child(saved)
	var built := saved._build_settings()
	# No audio or fx here, which the presentation's change handler drives.
	saved.settings.changed.disconnect(saved._on_setting_changed)
	_check(built.ok and saved.settings.set_value(&"master_volume", 0.35).ok and saved.settings.flush().ok, "an earlier session saves its settings")
	var app: StringName = saved.settings.app_namespace
	var profile: StringName = saved.settings.profile
	var store: GSSettingsStore = saved.settings.local_store
	var doc: Dictionary = store.load_document(app, profile).value
	doc["r_vis_mode"] = "off"
	(doc.get("values", {}) as Dictionary)["r_vis_mode"] = "off"
	_check(store.save_document(app, profile, doc).ok, "the old file is written")
	saved.free()
	var launched := FcPresentation.new()
	add_child(launched)
	var read := launched._build_settings()
	_check(read.ok and is_equal_approx(launched.settings.get_float(&"master_volume", 0.0), 0.35), "the next launch reads the old file")
	FcRenderCvars.apply()
	_check(FcRenderCvars.vis_mode == "both", "a default launch has r_vis_mode both", FcRenderCvars.vis_mode)
	launched.free()
	var bare := FcRenderCvars.culling_state(get_viewport())
	_check(int(bare["occluder_triangles"]) == 0 and int(bare["pvs_clusters"]) == 0, "with no map drawn the state counts nothing", str(bare))


## A culling node for [param got] set up under a level that is not in the tree yet, as a map load builds it.
func _level_off_tree(got: GSResult) -> Dictionary:
	var parent := Node3D.new()
	var drawn: GSMapDrawnWorld = GSMapDrawnWorld.attach(parent, got.value, {"props": true})
	var vis := GSMapVisibility.new()
	vis.run_headless = true
	parent.add_child(vis)
	var res := vis.setup(got.value, drawn.root)
	var headless := drawn.visibility == null
	drawn.visibility = vis
	FcRenderCvars.apply_world(drawn)
	return {"parent": parent, "drawn": drawn, "vis": vis, "res": res, "headless": headless}


## Checks one map; false when its world mesh is not on this box (a remote suite box gets fc-dm-maps without its
## git-ignored worlds/*/*.bin, so omaha-v2 is a skip there and a full check on a box with the maps).
func _map(id: StringName) -> bool:
	var map: FcMap = FcMap.by_id(id)
	var prefix := FcBspMap.world_prefix(String(map.id), String(map.manifest_path).get_base_dir())
	if prefix.is_empty():
		print("no %s world mesh on this box — skipped" % id)
		return false
	var got: GSResult = GSMapBspMesh.load_prefix(prefix)
	if not _check(got != null and got.ok, "%s: the converted world loads" % id, got.error.message if got != null and got.error != null else prefix):
		return true
	var scratch := Node3D.new()
	var plan := FcBspMap._draw_plan(scratch, String(id), got)
	scratch.free()
	_check(bool((plan.get("options", {}) as Dictionary).get("cull", true)), "%s: FC's draw plan leaves culling on" % id)
	get_viewport().use_occlusion_culling = false
	var level := _level_off_tree(got)
	var parent: Node3D = level["parent"]
	var drawn: GSMapDrawnWorld = level["drawn"]
	var vis: GSMapVisibility = level["vis"]
	var res: GSResult = level["res"]
	_check(level["headless"], "%s: headless, the drawn world gets no culling node" % id)
	if not _check(res.ok, "%s: GSMapVisibility sets up" % id, "" if res.ok else res.error.message):
		parent.free()
		return true
	add_child(parent)
	_check(vis.is_in_group(FcRenderCvars.VIS_GROUP) and vis.mode == GSMapVisibility.Mode.BOTH, "%s: fc_bsp_map's hook puts the culling under r_vis_mode (both)" % id)
	_check(get_viewport().use_occlusion_culling, "%s: a level built off the tree turns occlusion culling on when it enters" % id)
	var d := vis.describe()
	_check(vis.has_pvs(), "%s: the pack has a PVS" % id, "%d clusters" % d["clusters"])
	_check(int(d["occluder_triangles"]) > 0, "%s: the pack has a baked occluder mesh" % id, "%d triangles" % d["occluder_triangles"])
	var state := FcProfilerContext.culling_context()
	_check(state["r_vis_mode"] == "both" and state["occlusion_culling"] and state["occluder_triangles"] == d["occluder_triangles"] and state["pvs_clusters"] == d["clusters"], "%s: the profiler's context reports the culling in play" % id, str(state))
	var to_local := drawn.root.global_transform.affine_inverse()
	var hid := 0
	var sampled := 0
	var shown_sum := 0
	var items := 0
	for i in mini(SPAWNS, map.spawns.size()):
		var s: Transform3D = map.spawns[i * map.spawns.size() / mini(SPAWNS, map.spawns.size())]
		vis.update_from(to_local * (s.origin + Vector3.UP * 1.6))
		var c := vis.shown_count()
		items = c.y
		shown_sum += c.x
		sampled += 1
		if c.x < c.y:
			hid += 1
	print("  %s: %d items, %.0f drawn on average from %d spawns, %d of them hide part of the map" % [
		id, items, float(shown_sum) / maxf(1.0, sampled), sampled, hid])
	if id in PVS_HIDES:
		_check(sampled > 0 and hid * 2 >= sampled, "%s: the PVS hides part of the map from most spawns" % id, "%d of %d" % [hid, sampled])
	FcRenderCvars.vis_mode = "off"
	FcRenderCvars.apply()
	var c_off := vis.shown_count()
	_check(vis.mode == GSMapVisibility.Mode.OFF and c_off.x == c_off.y, "%s: r_vis_mode off draws the whole map" % id, "%d/%d" % [c_off.x, c_off.y])
	_check(not get_viewport().use_occlusion_culling, "%s: r_vis_mode off turns the viewport's occlusion culling back off" % id)
	FcRenderCvars.vis_mode = "both"
	FcRenderCvars.apply()
	vis.update_from(to_local * (map.spawns[0].origin + Vector3.UP * 1.6))
	var c_on := vis.shown_count()
	_check(vis.mode == GSMapVisibility.Mode.BOTH and (c_on.x < c_on.y or id not in PVS_HIDES), "%s: r_vis_mode both turns the culling back on" % id, "%d/%d" % [c_on.x, c_on.y])
	# A map change: the next level is built off the tree, the old one freed, then the next one added.
	var next := _level_off_tree(got)
	parent.free()
	add_child(next["parent"])
	_check(get_viewport().use_occlusion_culling, "%s: occlusion culling is on after a map change" % id)
	(next["parent"] as Node).free()
	await get_tree().process_frame
	return true
