extends GSGameCheckSuite

const FcMap := preload("../maps/fc_map.gd")
const FcBspMap := preload("../maps/fc_bsp_map.gd")
const FcImportedMaps := preload("../maps/fc_imported_maps.gd")
const FcRenderCvars := preload("../game/fc_render_cvars.gd")

## The converted maps' culling (gs-map's GSMapVisibility, attached by GSMapDrawnWorld on a windowed client): the benchmark maps
## carry a PVS and a baked occluder mesh, FC's draw plan leaves culling on, the PVS hides part of an enclosed map from most spawns,
## and r_vis_mode (FcRenderCvars) turns it off and back on through fc_bsp_map.gd's hook. Headless the drawn world gets no
## culling node, so this one is built by hand with run_headless. Skips (exit 0, says so) a map that is not linked.
## Measured draws per mode on a GPU box: tools/perf_bench.gd `--vis-mode off` against the default, `--ablate rstate`.
## gs-map's tools/shot_vis_proof.sh, GTX 1660 Ti, 640x360, draws summed over 6 spots, 2026-12-21, off / pvs / occluders / both:
## cp-orange-x3 1909 / 1752 / 1575 / 1472 (-23%); omaha-v2 1784 / 1784 / 1780 / 1779 (the culling runs and finds nothing to hide).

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
	var parent := Node3D.new()
	add_child(parent)
	var drawn: GSMapDrawnWorld = GSMapDrawnWorld.attach(parent, got.value, {"props": true})
	_check(drawn.visibility == null, "%s: headless, the drawn world gets no culling node" % id)
	var vis := GSMapVisibility.new()
	vis.run_headless = true
	parent.add_child(vis)
	var res := vis.setup(got.value, drawn.root)
	if not _check(res.ok, "%s: GSMapVisibility sets up" % id, "" if res.ok else res.error.message):
		parent.queue_free()
		return true
	var d := vis.describe()
	_check(vis.has_pvs(), "%s: the pack has a PVS" % id, "%d clusters" % d["clusters"])
	_check(int(d["occluder_triangles"]) > 0, "%s: the pack has a baked occluder mesh" % id, "%d triangles" % d["occluder_triangles"])
	FcRenderCvars.vis_mode = "both"
	drawn.visibility = vis
	FcRenderCvars.apply_world(drawn)
	_check(vis.is_in_group(FcRenderCvars.VIS_GROUP) and vis.mode == GSMapVisibility.Mode.BOTH, "%s: fc_bsp_map's hook puts the culling under r_vis_mode (both)" % id)
	_check(get_viewport().use_occlusion_culling, "%s: occluders on turn the viewport's occlusion culling on" % id)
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
	parent.queue_free()
	await get_tree().process_frame
	return true
