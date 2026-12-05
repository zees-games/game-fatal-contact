extends GSGameCheckSuite

## Footage review theme E (MASTER.md, "Characters"), measured on the figure the client draws for every FcAvatars body: no head
## surface is a bare white disc (the corpse's helmet), the held weapon points forward and not at the sky standing or crouched
## (the bot at f51), and a crouch is lower than a stand. The podium's missing avatars are a gs-ui gap (Nightly
## fc-footage-2026-12-05) and stay a printed KNOWN line until the addon takes avatars, not a failing check.

const FcAvatars := preload("../game/fc_avatars.gd")
const FcPlayerTunables := preload("../game/fc_player_tunables.gd")
## A head surface this light, this grey and without a texture is the helmet disc of the footage.
const WHITE_VALUE := 0.88
const WHITE_SATURATION := 0.12
## The muzzle may point this far above the horizon (degrees) held at the hip.
const MAX_MUZZLE_PITCH_DEG := 50.0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _figure(part: String) -> GSHumanoidFigure:
	var key := StringName("arena-player-00000007")
	var avatar := FcAvatars.stock_avatar(key)
	avatar.set_part(FcAvatars.SLOT_BODY, StringName("fc_body_" + part))
	var fig := GSHumanoidFigure.new()
	add_child(fig)
	fig.build(FcAvatars.look_of(avatar, key), FcPlayerTunables.stand_height_m())
	return fig


## Head-height surfaces (above 85 percent of the height) whose material is white and untextured.
func _white_discs(fig: GSHumanoidFigure) -> Array[String]:
	var out: Array[String] = []
	var top := fig.global_position.y + fig.height
	for m in fig.find_children("*", "MeshInstance3D", true, false):
		var mi := m as MeshInstance3D
		if mi.mesh == null or not mi.visible:
			continue
		var box := mi.global_transform * mi.get_aabb()
		if box.get_center().y < top - 0.15 * fig.height:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s) as BaseMaterial3D
			if mat != null and mat.albedo_texture == null and mat.albedo_color.v > WHITE_VALUE and mat.albedo_color.s < WHITE_SATURATION:
				out.append("%s/%d" % [mi.name, s])
	return out


## World y of the crown mount, which follows the head bone (a skinned mesh's AABB stays in the bind pose, so it cannot tell a crouch).
func _top_y(fig: GSHumanoidFigure) -> float:
	var crown := fig.attachment(&"head_top")
	return crown.global_position.y if crown != null else -INF


func _run() -> void:
	for part in FcAvatars.BODIES:
		var id := String(part).trim_prefix("fc_body_")
		var fig := _figure(id)
		for i in 4:
			await get_tree().process_frame
		var discs := _white_discs(fig)
		_check(discs.is_empty(), "%s: no bare white head surface" % id, ", ".join(discs))
		fig.set_hold(1)
		fig.aim(0.0)
		for i in 6:
			await get_tree().process_frame
		var hand := fig.attachment(&"right_hand")
		var pitch := 0.0
		if hand != null:
			var fwd := -hand.global_basis.z
			pitch = rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0)))
		_check(hand != null and pitch < MAX_MUZZLE_PITCH_DEG, "%s: the held weapon does not point at the sky" % id, "%.0f deg" % pitch)
		var stand_top := _top_y(fig)
		# Driven by hand: the figure's own tick measures its motion from its position and would overwrite the stance.
		fig.auto_animate = false
		fig.set_motion({"crouched": true})
		for i in 12:
			fig.animate(0.0, 0.1)
			await get_tree().process_frame
		var chand := fig.attachment(&"right_hand")
		var cpitch := 0.0
		if chand != null:
			cpitch = rad_to_deg(asin(clampf((-chand.global_basis.z).y, -1.0, 1.0)))
		_check(chand != null and cpitch < MAX_MUZZLE_PITCH_DEG, "%s: crouched, the held weapon does not point at the sky" % id, "%.0f deg" % cpitch)
		var crouch_top := _top_y(fig)
		_check(crouch_top < stand_top - 0.1, "%s: a crouched figure is lower than a standing one" % id, "stand %.2f crouch %.2f amount %.2f" % [stand_top, crouch_top, fig.crouch_amount])
		fig.queue_free()
	print("KNOWN podium: gs-ui GSWinnerReveal draws names and bars only; avatars on the podium wait on the addon (Nightly fc-footage-2026-12-05)")
	_report(4 * FcAvatars.BODIES.size())
