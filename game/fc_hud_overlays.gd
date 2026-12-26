@tool
extends "fc_hud_labels.gd"

## The HUD's full-screen overlays: sizing one to the whole viewport, and the red hurt edge.


## Covers the whole viewport, like the blind: the HUD's own size leaves the safe-area strip showing.
func _fill_viewport(control: Control) -> void:
	if not is_inside_tree():
		return
	var inverse := get_global_transform().affine_inverse()
	control.position = inverse * Vector2.ZERO
	control.size = inverse.basis_xform(get_viewport_rect().size)


## Frames the hurt overlay is drawn faintly under the cover; its shader compiled on the first hit otherwise.
const HURT_WARM_FRAMES := 3
var _hurt_warm_frames := 0


## Draws the hurt overlay faintly for a few frames (the prewarm calls this under the loading cover).
func warm_hurt() -> void:
	_hurt_warm_frames = HURT_WARM_FRAMES


## The rim from low health never goes deeper than this, and eases to [constant HURT_LOW_SETTLED] of it after [constant HURT_LOW_EASE_SEC] seconds
## of staying hurt: footage showed a player at 2 HP with the screen edge red for 28 s, which hid the map they were fighting on.
const HURT_LOW_MAX := 0.55
const HURT_LOW_SETTLED := 0.55
const HURT_LOW_EASE_SEC := 5.0
var _low_since_msec := -1


## 1 when the player just got hurt, easing to [constant HURT_LOW_SETTLED] the longer they stay hurt; restarts when health recovers.
func _low_health_ease(low: bool) -> float:
	if not low:
		_low_since_msec = -1
		return 1.0
	var now := Time.get_ticks_msec()
	if _low_since_msec < 0:
		_low_since_msec = now
	var age := float(now - _low_since_msec) / 1000.0
	return lerpf(1.0, HURT_LOW_SETTLED, clampf(age / HURT_LOW_EASE_SEC, 0.0, 1.0))


## Blood for the followed player's wounds, and over your own dead eyes; none otherwise while dead, with gore off or before the server's rules are known.
var _blood_player: Object = null
var _blood_msec := 0
var _blood_was_dead := false


func _present_blood(live: bool, warming: bool) -> void:
	if blood_overlay == null:
		return
	var now := Time.get_ticks_msec()
	var delta := clampf(float(now - _blood_msec) / 1000.0, 0.0, 0.25)
	_blood_msec = now
	var fraction := -1.0
	var gore := blood_settings == null or blood_settings.get_bool(&"gore", true)
	if live and gore and player.health != null and player.health.max_health > 0.0:
		if player != _blood_player:
			var _cleared := blood_overlay.follow(-1.0, 0.0, null)
			_blood_player = player
		fraction = player.health.health / player.health.max_health
	var strength := blood_overlay.follow(fraction, delta, blood_rules)
	var opacity: float = blood_rules.blood_opacity if blood_rules != null else 0.0
	var dead: bool = blood_dead > 0.0 and gore and blood_rules != null and blood_rules.blood
	if dead:
		strength = blood_dead
		opacity = minf(1.0, opacity * 1.4)
	if dead != _blood_was_dead:
		_blood_was_dead = dead
		blood_overlay.death_look(dead)
	if warming:
		# Its shader compiles under the loading cover too.
		strength = maxf(strength, 0.5)
		opacity = 0.01
	if strength > 0.0:
		_fill_viewport(blood_overlay)
	blood_overlay.draw_strength(strength, opacity)


## The red edge from low health and from a flash. Clear while dead: a corpse's zero health would hold it at full strength through the next round.
func _present_hurt(live: bool) -> void:
	if hurt_overlay == null:
		return
	live = live and player.is_alive()
	_present_blood(live, _hurt_warm_frames > 0)
	var hurt := 0.0
	if not live:
		_low_since_msec = -1
	if live and player.health != null and player.health.max_health > 0.0:
		var fraction := player.health.health / player.health.max_health
		hurt = clampf((HURT_FROM - fraction) / HURT_FROM, 0.0, 1.0)
		# Squared: a wounded player sees a thin red rim that deepens near death, never a red screen at a third of health.
		hurt *= hurt
		hurt = minf(hurt, HURT_LOW_MAX) * _low_health_ease(hurt > 0.0)
	if live and flash_source != null and is_instance_valid(flash_source):
		var flash: Color = flash_source.get(&"flash_colour")
		hurt = maxf(hurt, minf(flash.a * HURT_PULSE_GAIN, HURT_PULSE_MAX))
	if _hurt_warm_frames > 0:
		# Under the loading cover: a faint edge for a few frames so the overlay's shader compiles now, not on the first hit.
		_hurt_warm_frames -= 1
		hurt = maxf(hurt, 0.01)
	hurt_overlay.modulate.a = hurt
	if hurt > 0.0:
		_fill_viewport(hurt_overlay)
