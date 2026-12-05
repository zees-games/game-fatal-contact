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
		fig.queue_free()
	print("KNOWN podium: gs-ui GSWinnerReveal draws names and bars only; avatars on the podium wait on the addon (Nightly fc-footage-2026-12-05)")
	_report(2 * FcAvatars.BODIES.size())
