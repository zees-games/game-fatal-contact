extends RefCounted
## headless_killcam's footage-1217 checks (the dead player's gun stays off, the replay's hands) and its kill mesh ids, split out for the size gate.

const Prewarm := preload("../game/fc_client_prewarm.gd")
const HitchCvars := preload("../game/fc_hitch_cvars.gd")
const ViewCvars := preload("../game/fc_view_cvars.gd")
const KillPov := preload("../game/fc_kill_pov.gd")
const KillPovView := preload("../game/fc_kill_pov_view.gd")
const ViewarmsScreen := preload("viewarms_screen.gd")


## The dead player's own gun and camera stay off through the kill view.
static func check_own_gun_off(suite: Node, kv: Object) -> void:
	# footage-1217 seg3 #20: the dead player's own gun drew over the killer's screen (its camera taken back each frame).
	var own_shown := 0
	for _i in 10:
		await suite.get_tree().process_frame
		var vm: Node3D = suite._client.get("view_model")
		var own_cam: Camera3D = suite._client.get("player").camera if suite._client.get("player") != null else null
		if (vm != null and vm.is_visible_in_tree()) or (own_cam != null and own_cam.current) or not kv.camera.current:
			own_shown += 1
	suite._check(own_shown == 0, "the dead player's own gun and camera stay off for every frame of the kill view", "%d of 10 frames" % own_shown)


## A death's replay draws the killer's gun held: the shared arms shown, both hands' knuckles inside the replay lens's
## 16:9 frame, for the heavy and the sidearms too. footage-1217 seg2 t233: the dead player's free camera showed a
## firing gun with no arm or hand on it.
static func check(suite: Node, view: KillPovView, cam: Camera3D, aux: PackedFloat32Array, eye: Vector3, dir: Vector3) -> void:
	var bad: Array[String] = []
	var tried := 0
	var off_layer: Array[String] = []
	var bare: Array[String] = []
	for id: StringName in [&"minigun", &"bullpup", &"pistol", &"machine_pistol", &"battle_rifle", &"marksman"]:
		if not AwWeaponArtTable.table().has(String(id)):
			continue
		var held := aux.duplicate()
		held[0] = float(String(id).hash() & 0xFFFFFF)
		for i in 30:
			# The host or client sets the replay lens afresh each frame (the recorded fov); present() scales it.
			cam.fov = 75.0
			cam.look_at_from_position(eye, eye + dir)
			view.present.call({"camera": cam, "aux": held, "fov": 75.0, "behind": false})
			# footage-1224 12:36: the kill's first frames drew the gun and gloves with no sleeves (the arms still fitting).
			if i == 0 and view.arms != null and view.hands.visible and view.arms.arms() != null and not view.arms.arms().is_visible_in_tree():
				bare.append(String(id))
			await suite.get_tree().physics_frame
		if view.hands == null or view.hands.equipped() != id:
			bad.append("%s: not held (%s)" % [id, view.hands.equipped() if view.hands != null else &"-"])
		elif view.arms == null:
			view.present.call({})
			print("SKIP replay hands: this build draws the view model's own sleeves")
			return
		else:
			tried += 1
			var seen := ViewarmsScreen.hands_of(view.arms, cam)
			var shown := view.arms.is_visible_in_tree()
			for hand: GSViewHand in view.arms.hands():
				shown = shown and hand.is_visible_in_tree()
			for node: Node in view.arms.find_children("*", "VisualInstance3D", true, false):
				if (node as VisualInstance3D).layers != 1 << (view.hands.view_layer - 1) and off_layer.size() < 4:
					off_layer.append("%s/%s: %d" % [id, node.name, (node as VisualInstance3D).layers])
			# Each hand's middle inside the frame: the replay draws the live hip hold, whose HUD-column margin is the live
			# game's own check (headless_viewarms), not this one's.
			var framed := (seen.boxes as Dictionary).size() >= 2
			for box: Rect2 in (seen.boxes as Dictionary).values():
				var mid := box.get_center()
				framed = framed and mid.x >= 0.0 and mid.x <= 1.0 and mid.y >= 0.0 and mid.y <= ViewarmsScreen.SCREEN_BOTTOM_Y
			if not shown or not framed:
				bad.append("%s: shown %s wall %.2f speed %.1f%s" % [id, shown, view.hands.wall_amount(), held[KillPov.SPEED], seen.line])
		view.present.call({})
	suite._check(tried >= 4 and bare.is_empty(), "the kill view's first frame draws the arms with the gun", str(bare))
	suite._check(tried >= 4 and bad.is_empty(), "a replayed kill draws the killer's arms holding the gun, both hands inside the frame", "%d tried %s" % [tried, bad])
	# The judge's battle_rifle clip: with the killer at a wall the replay's gun was drawn over it by the wall-free pass and the hands were not, for 20 frames.
	suite._check(tried >= 4 and off_layer.is_empty(), "the killer's arms are on the gun's view layer, so a near wall never hides the hands alone", str(off_layer))


## killview_equip (261 ms in the owner's match): with deferred views the cover held only the carried and default guns
## on the kill view, so a killer's other gun was equipped cold on the kill screen. Under the cover it now holds all.
static func check_kill_mesh_ids(suite: Node) -> void:
	var table: Array = AwWeaponArtTable.table().keys()
	var cover: Array = []
	for id: Variant in table.slice(0, 2):
		cover.append(AwWeaponArtTable.table()[id])
	suite._check(HitchCvars.VARS.has(&"cl_killview_warm_all") and HitchCvars.killview_warm_all, "cl_killview_warm_all is a hitch cvar, on by default")
	suite._check(is_equal_approx(AwViewOverlay.release_idle_sec, ViewCvars.DEFAULT_IDLE_SEC) and ViewCvars.DEFAULT_IDLE_SEC < 4.0, "cl_view_overlay_idle_sec holds idle overlay ports shorter than the addon's 4 s", str(AwViewOverlay.release_idle_sec))
	var all: Array = Prewarm.kill_mesh_ids(cover, false, true)
	suite._check(table.size() > 2 and all.size() == table.size(), "with late views the cover holds every weapon on the kill view", "%d of %d" % [all.size(), table.size()])
	suite._check(Prewarm.kill_mesh_ids(cover, false, false) == table.slice(0, 2), "cl_killview_warm_all 0 holds only the cover's guns")
	var late: Array = []
	for id: Variant in table:
		late.append(AwWeaponArtTable.table()[id])
	suite._check(Prewarm.late_kill_ids(late, all).is_empty() and Prewarm.late_kill_ids(late, table.slice(0, 2)).size() == table.size() - 2,
		"the late views hold on the kill view only what the cover did not")
