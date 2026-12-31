extends GSGameCheckSuite

## Windows can deliver a quick Shift tap release first, press second (the release comes from raw input, read before the frame's key messages),
## which left Dash held. The order is replayed here; the next event saying Shift is up must let go.

const FcHeldRelease := preload("../game/fc_held_release.gd")
const DASH := &"gs_fps_sprint"

class Sampler extends RefCounted:
	var actions := {"sprint": &"gs_fps_sprint"}


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _run() -> void:
	print("arena: a Shift release that arrives before its press does not stay held")
	if not InputMap.has_action(DASH):
		InputMap.add_action(DASH)
	InputMap.action_erase_events(DASH)
	InputMap.action_add_event(DASH, _shift(true))
	var sampler := Sampler.new()
	FcHeldRelease.shift_can_stick = true

	for echo: bool in [false, true]:
		var kind := "an auto-repeat" if echo else "a press"
		await _feed(_shift(false))
		var late := _shift(true)
		late.echo = echo
		await _feed(late)
		_check(Input.is_action_pressed(DASH), "the reversed order holds Dash (%s)" % kind)
		await _heal(_motion(true), sampler)
		_check(Input.is_action_pressed(DASH), "a mouse move with Shift down keeps it (%s)" % kind)
		await _heal(_motion(false), sampler)
		_check(not Input.is_action_pressed(DASH), "a mouse move with Shift up lets it go (%s)" % kind)

	# Another key held for the same action is not Shift's to release.
	var other := InputEventKey.new()
	other.physical_keycode = KEY_F
	other.keycode = KEY_F
	other.pressed = true
	InputMap.action_add_event(DASH, other)
	await _feed(other)
	await _feed(_shift(true))
	await _heal(_motion(false), sampler)
	_check(Input.is_action_pressed(DASH), "Dash held on another key stays held")
	Input.action_release(DASH)

	FcHeldRelease.shift_can_stick = false
	await _feed(_shift(true))
	await _heal(_motion(false), sampler)
	_check(Input.is_action_pressed(DASH), "off Windows nothing is released")
	Input.action_release(DASH)
	_report()
	get_tree().quit(0 if _failed == 0 else 1)


func _shift(pressed: bool) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = KEY_SHIFT
	event.physical_keycode = KEY_SHIFT
	event.pressed = pressed
	event.shift_pressed = pressed
	return event


func _motion(shift: bool) -> InputEventMouseMotion:
	var event := InputEventMouseMotion.new()
	event.relative = Vector2.ONE
	event.shift_pressed = shift
	return event


func _feed(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await get_tree().process_frame


func _heal(event: InputEvent, sampler: Object) -> void:
	GSSimFcFireKeys.heal_shift(FcHeldRelease, event, sampler, null)
	Input.flush_buffered_events()
	await get_tree().process_frame
