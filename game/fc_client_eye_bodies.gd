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
	_killview_eye_killer = null
	if game == null or killview == null or killview.kv == null or killview.kv.rules.camera != GSKillViewRules.Camera.EYE:
		return
	var killer := game.player_for(killer_id) if killer_id != 0 else null
	if killer == null or killer == player:
		return
	_killview_eye_killer = killer
	_keep_killview_killer_hidden()

func _keep_killview_killer_hidden() -> void:
	if _killview_eye_killer == null:
		return
	if not is_instance_valid(_killview_eye_killer) or killview == null or not killview.is_active():
		_show_killview_killer()
		return
	if _killview_eye_killer.body_mesh != null:
		_killview_eye_killer.body_mesh.visible = false

func _show_killview_killer() -> void:
	var killer := _killview_eye_killer
	_killview_eye_killer = null
	if is_instance_valid(killer) and killer.is_alive() and killer.body_mesh != null:
		killer.body_mesh.visible = true
	_present_eye_view_body(true)

## The player whose live body the death view hides because it looks out of their eye; null when none is.
var _eye_view_body: FcPlayer = null

## gs-spectate's first-person and freeze cameras sit at the watched player's eye (`camera_of`), and nothing hid that player's live body: once the kill
## view handed back, the dead player looked out from inside the killer's figure and held gun (bare arms and a scope filling the screen, footage 1217
## #6). Hidden while watched so, shown again when the view moves on or you respawn.
func _present_eye_view_body(replay_over := false) -> void:
	var watched := _eye_watched_player(replay_over)
	if watched != _eye_view_body:
		var was := _eye_view_body
		_eye_view_body = watched
		if is_instance_valid(was) and was != _killview_eye_killer and was.is_alive() and was.body_mesh != null:
			was.body_mesh.visible = true
	if watched != null and watched.body_mesh != null:
		watched.body_mesh.visible = false

## gs-spectate from API 5 can read a view without waking its sweep; an older one takes the key alone, so the call is by name.
var _view_reads_only := GSAddonApi.build_level("gs_spectate") >= 5

func _eye_watched_player(replay_over: bool) -> FcPlayer:
	if game == null or game.spectate == null or game.spectate.manager == null or player == null or player.is_alive():
		return null
	if not replay_over and ((killview != null and killview.is_active()) or (killcam != null and killcam.is_playing())):
		return null
	var key := str(player.player_id)
	if not game.spectate.is_spectating(key):
		return null
	var manager := game.spectate.manager
	var view: GSSpectatorView = manager.call(&"view", key, false) if _view_reads_only else manager.view(key)
	if (view.mode != GSSpectatorView.Mode.FIRST_PERSON and view.mode != GSSpectatorView.Mode.FREEZE_CAM) or view.target == "":
		return null
	var watched := game.player_for(int(view.target))
	return null if watched == player else watched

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
