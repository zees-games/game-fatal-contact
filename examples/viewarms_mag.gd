extends RefCounted
## headless_viewarms' "is the magazine seen leaving and entering, in the support hand" measure, split out for the file size gate.

## The real match judge saw the SMG's reload as a support glove travelling round an empty magwell while the count jumped 0 to
## 30 (FC lane B rm12 smg D1, D2 and D8, 2026-12-18): the magazine was pulled below the screen's edge or under the HUD's
## ammo and slot column, so no frame showed it, and the glove floated in the air beside the gun. Measured on the real client's
## real reload: the magazine out of its well, drawn on the screen clear of the HUD's corner, for at least MAG_SEEN_S, and the
## support glove within MAG_HAND_SHARE of the screen's height of it for at least MAG_HELD_SHARE of that time.
const MAG_SEEN_S := 0.35
const MAG_HAND_SHARE := 0.12
const MAG_HELD_SHARE := 0.6
## How far (a share of the screen's height) the magazine's centre must be from where it sits in the gun to count as out.
const MAG_OUT_SHARE := 0.04
## The HUD's ammo and weapon slot column, bottom right, as shares of the screen (the rifle's D2 and the SMG's frames).
const HUD_CORNER := Rect2(0.86, 0.6, 0.14, 0.4)
const EDGE := 0.02
## The magazine's larger drawn side out of the well, as a share of the screen's height: at the judge's sheet size a smaller
## one reads as a fleck in the glove (rm12 smg frame 12).
const MAG_TALL_MIN := 0.15
## How far (a share of the screen's height) the fresh magazine must be shown from its seat at least once: raised straight
## under the receiver it stayed behind the gun and inside the glove, and the judge saw no magazine at all (rm14 smg D2, rifle D2).
const MAG_CLEAR_MIN := 0.09

## Guns checked: every rifle-style magazine gun, as a family (the judge saw the SMG and rifle reload empty-handed, rm12-rm14);
## the bullpup is out until its model has its own magazine node (measured on another part, 0.56 m from the glove).
const WEAPONS: Array[StringName] = [&"smg", &"rifle", &"carbine", &"battle_rifle", &"burst_rifle", &"marksman", &"drum_shotgun"]


## One reload frame into [param into] (keys mag_*, made on first use).
static func frame(suite: Node, into: Dictionary) -> void:
	var vm: AwViewModel = suite._client.get("view_model")
	var camera: Camera3D = suite._client.get("player").camera
	var held: GSPlayerViewArms = (suite._client.get("view_arms") as Node3D).get(&"arms")
	var now := Time.get_ticks_msec()
	var last: int = into.get("mag_ms", now)
	into["mag_ms"] = now
	into["mag_n"] = int(into.get("mag_n", 0)) + 1
	var mag := _magazine(vm)
	var hands := held.hands()
	if mag == null or hands.size() < 2:
		return
	var size := camera.get_viewport().get_visible_rect().size
	var at := camera.unproject_position(mag.global_transform * AwViewModel.HandReach.bounds_in(mag, mag).get_center())
	if not into.has("mag_rest"):
		into["mag_rest"] = at
	var share := Vector2(at.x / size.x, at.y / size.y)
	var out: bool = at.distance_to(into.mag_rest) / size.y >= MAG_OUT_SHARE
	var on_screen := Rect2(EDGE, EDGE, 1.0 - 2.0 * EDGE, 1.0 - 2.0 * EDGE).has_point(share) and not HUD_CORNER.has_point(share) \
			and not camera.is_position_behind(mag.global_position)
	if not out:
		return
	into["mag_out"] = int(into.get("mag_out", 0)) + 1
	if not on_screen:
		into["mag_off"] = "%.2f, %.2f" % [share.x, share.y]
		return
	var dt := float(now - last) / 1000.0
	into["mag_seen"] = float(into.get("mag_seen", 0.0)) + dt
	into["mag_clear"] = maxf(float(into.get("mag_clear", 0.0)), at.distance_to(into.mag_rest) / size.y)
	into["mag_tall"] = maxf(float(into.get("mag_tall", 0.0)), _drawn_size(camera, mag) / size.y)
	var depth := -(camera.global_transform.affine_inverse() * (mag.global_transform * AwViewModel.HandReach.bounds_in(mag, mag).get_center())).z
	into["mag_near"] = minf(float(into.get("mag_near", 99.0)), depth)
	into["cam_near"] = camera.near
	var hand := camera.unproject_position(hands[1].global_position)
	if hands[1].is_visible_in_tree() and hand.distance_to(at) / size.y <= MAG_HAND_SHARE:
		into["mag_held"] = float(into.get("mag_held", 0.0)) + dt


static func check(suite: Node, id: StringName, from: Dictionary) -> void:
	if not id in WEAPONS:
		return
	var seen: float = from.get("mag_seen", 0.0)
	var held: float = from.get("mag_held", 0.0)
	var tall: float = from.get("mag_tall", 0.0)
	var clear: float = from.get("mag_clear", 0.0)
	suite._check(seen >= MAG_SEEN_S and held >= seen * MAG_HELD_SHARE and tall >= MAG_TALL_MIN and clear >= MAG_CLEAR_MIN,
		"%s reload: the magazine is seen out of its well, on the screen clear of the HUD's corner, for %.2f s (at least %.2f), in the support glove for %.0f%% of it (at least %.0f%%), drawn up to %.2f of the screen's height (at least %.2f), shown %.2f of it from its seat (at least %.2f)" % [id, seen, MAG_SEEN_S, 100.0 * held / maxf(seen, 0.001), 100.0 * MAG_HELD_SHARE, tall, MAG_TALL_MIN, clear, MAG_CLEAR_MIN],
		"%d frames, %d with it out, last out off the screen at %s, nearest %.3f m (camera near %.3f)" % [from.get("mag_n", 0), from.get("mag_out", 0), from.get("mag_off", "-"), from.get("mag_near", -1.0), from.get("cam_near", -1.0)])


## The larger side of [param mag]'s box as drawn, in pixels.
static func _drawn_size(camera: Camera3D, mag: Node3D) -> float:
	var box := AwViewModel.HandReach.bounds_in(mag, mag)
	var drawn := Rect2(camera.unproject_position(mag.global_transform * box.position), Vector2.ZERO)
	for i in 8:
		drawn = drawn.expand(camera.unproject_position(mag.global_transform * box.get_endpoint(i)))
	return maxf(drawn.size.x, drawn.size.y)


## The magazine in sight: the gun's own while the reload carries it, else the first built magazine drawn.
static func _magazine(vm: AwViewModel) -> Node3D:
	var props: Node = vm.get(&"_props")
	if props != null:
		var own: Variant = props.get(&"_own")
		if own is Node3D and is_instance_valid(own) and (own as Node3D).is_visible_in_tree():
			return own
		for child in props.get_children():
			if child is Node3D and (child as Node3D).visible and child.get_meta(&"part", &"") in [&"box_magazine", &"drum_magazine", &"ammo_box"]:
				return child
	return null
