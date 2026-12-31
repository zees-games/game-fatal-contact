extends "fc_client_level.gd"

const FcHurtVoices := preload("fc_hurt_voices.gd")
const FcHurtSway := preload("fc_hurt_sway.gd")

## Which live bodies the kill view and the death view keep hidden around the eye.

## The killer whose live body an eye-view kill view keeps hidden; null when none is.
var _killview_eye_killer: FcPlayer = null

## The gun's knock when hit; it listens to whichever body is the local one ([method _hear_the_local_player]).
var _hurt_sway: FcHurtSway = null

## At the killer's eye, the killer's live body stands where the recording's eye is: the replay's posing covers it only once its first moment is drawn,
## and only when it finds the kill and the killer in the sample. Until then the live figure drew around the lens for the first frame, a see-through
## pink and red wedge at the screen's edge (footage 1217 #20).
func _hide_killview_killer(killer_id: int) -> void:
	GSSimFcRecoil.hide_killer(self, killer_id)


func _keep_killview_killer_hidden() -> void:
	GSSimFcRecoil.keep_killer(self)


func _show_killview_killer() -> void:
	GSSimFcRecoil.show_killer(self)


## The player whose live body the death view hides because it looks out of their eye; null when none is.
var _eye_view_body: FcPlayer = null

## gs-spectate from API 5 can read a view without waking its sweep; an older one takes the key alone (`GSSimFcSpectator`).
var _view_reads_only := GSAddonApi.build_level("gs_spectate") >= 5

## Lets the gun's knock hear [param body]'s hits.
func _follow_hits(body: FcPlayer) -> void:
	if _hurt_sway != null:
		_hurt_sway.follow(body)

## The hurt grunts, the blood at the view's edge and the gun's sway, set by the server's `fc_hurt_*` and `fc_blood_screen*` cvars.
func _build_hurt_feedback() -> void:
	if game == null or hud == null or presentation == null:
		return
	hud.blood_rules = game.hurt_rules
	hud.blood_settings = presentation.settings
	var voices := FcHurtVoices.new()
	voices.name = "HurtVoices"
	voices.game = game
	voices.presentation = presentation
	voices.local_fn = func() -> Node: return player
	voices.ear_fn = func() -> Vector3:
		var camera := get_viewport().get_camera_3d()
		return camera.global_position if camera != null else Vector3.ZERO
	add_child(voices)
	_hurt_sway = FcHurtSway.new()
	_hurt_sway.name = "HurtSway"
	_hurt_sway.rules = game.hurt_rules
	_hurt_sway.local_fn = func() -> Node: return player
	_hurt_sway.model_fn = func() -> Node: return view_model
	add_child(_hurt_sway)
