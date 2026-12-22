extends RefCounted
## headless_killcam's footage-1217 checks (the dead player's gun stays off, the replay's hands), split out for the size gate.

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
	for id: StringName in [&"minigun", &"bullpup", &"pistol", &"machine_pistol", &"battle_rifle", &"marksman"]:
		if not AwWeaponArtTable.table().has(String(id)):
			continue
		var held := aux.duplicate()
		held[0] = float(String(id).hash() & 0xFFFFFF)
		for i in 30:
			# The host or client sets the replay lens afresh each frame (the recorded fov); present() scales it.
			cam.fov = 75.0
			cam.look_at_from_position(eye, eye + dir)
			view.present({"camera": cam, "aux": held, "fov": 75.0, "behind": false})
			await suite.get_tree().physics_frame
		if view.hands == null or view.hands.equipped() != id:
			bad.append("%s: not held (%s)" % [id, view.hands.equipped() if view.hands != null else &"-"])
		elif view.arms == null:
			view.present({})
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
		view.present({})
	suite._check(tried >= 4 and bad.is_empty(), "a replayed kill draws the killer's arms holding the gun, both hands inside the frame", "%d tried %s" % [tried, bad])
	# The judge's battle_rifle clip: with the killer at a wall the replay's gun was drawn over it by the wall-free pass and the hands were not, for 20 frames.
	suite._check(tried >= 4 and off_layer.is_empty(), "the killer's arms are on the gun's view layer, so a near wall never hides the hands alone", str(off_layer))
