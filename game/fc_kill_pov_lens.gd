extends "fc_kill_pov_arms.gd"

## What gs-sim's frame of the kill view (`GSSimFcKillScreen`) reads off it: the replay lens held out of walls and kicked
## with the killer's recoil, split out of fc_kill_pov_view.gd (file size gate).

const KillPov := preload("fc_kill_pov.gd")
const FcKillPovRecoil := preload("fc_kill_pov_recoil.gd")
const FcPlayer := preload("fc_player.gd")
const FcAttach := preload("fc_attach.gd")

## Layers the replay lens must stay out of (world and props); 0 skips the clearance.
var world_mask := 0
## The killer's view model; the lens takes its aim zoom.
var hands: AwViewModel = null
## The killer's recoil, shot by shot, on the replay camera.
var recoil := FcKillPovRecoil.new()
## gs-sim's frame of the killer's screen, made on first use.
var _screen: RefCounted = null


## [member _screen]; null without the library, and the kill view then shows no hands.
# hot-script: hook made once a view, then a compare.
func _native_screen() -> RefCounted:
	if _screen == null and FcViewArms.bind_native() and ClassDB.class_exists(&"GSSimFcKillScreen"):
		_screen = ClassDB.instantiate(&"GSSimFcKillScreen")
		_screen.setup(FcViewArms.GloveCuff, FcViewArms._follower)
	return _screen


## Returns [key, look] of the killer now playing; unset draws a stock person.
var killer_look_fn: Callable = Callable()


# hot-script: hook wired once, when the kill view is mounted.
## The killer of [param target]'s kill: their arms' look, and their gun's fittings each time the replay shows another gun.
func _wire_killer(game: Object, target: Object) -> void:
	killer_look_fn = func() -> Array: return look_for(game, killer_of(target))
	recoil.on_weapon = func(id: StringName) -> void: _dress_killer_gun(killer_of(target), id)


# hot-script: hook once per weapon change in a replay.
## The optic and the rest of what the killer's [param id] wears, on the replayed view model: without it the replay aims
## down a bare gun where the killer saw a scope.
func _dress_killer_gun(killer: int, id: StringName) -> void:
	if hands == null or killer == 0 or rules == null or not rules.has_method(&"player_for"):
		return
	var p := rules.call(&"player_for", killer) as FcPlayer
	if p == null:
		return
	var fitting: GSWeaponFitting = null
	var arsenal := p.arsenal
	if p.mirrored:
		var catalogue := FcPlayer.weapon_catalogue()
		var def: GSWeaponDef = catalogue.get_def(id) if catalogue.has(id) else null
		if p.mirror_weapon == id and def != null and FcAttach.catalogue().code_bits(def) <= GSWeaponNetSync.FITTED_BITS:
			fitting = FcAttach.catalogue().decode(def, p.mirror_fitted)
	elif arsenal != null and arsenal.current() != null and arsenal.current().id() == id:
		fitting = arsenal.fitting_at(arsenal.current_slot())
	hands.set_fitting(fitting)
