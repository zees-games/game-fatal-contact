extends RefCounted
## Lets go of every action the sampler and the binding table poll. A key released while another window has the keyboard (alt-tab, an OS dialog) sends
## no release event here, and every held input here is polled each tick: without this a Shift or Duck let go elsewhere would still read as held on
## return, which is a stuck sprint. Also heals the Shift that Windows itself leaves stuck (heal_shift). Lives outside the client's hot-path file.

static func release_all(sampler: Object, presentation: Object) -> void:
	if sampler != null:
		for role: String in sampler.actions:
			_release(sampler.actions[role])
	if presentation != null and presentation.bindings != null:
		for row in presentation.bindings.rows:
			_release(row.get("action", ""))


## Windows drops the legacy Shift key-up and takes the release from raw input, which it reads before the frame's key messages: a Shift that was
## pressed (or auto-repeated) and let go within one frame arrives release first, press second, and stays held until tapped again. Mouse and other
## key events carry the OS's own Shift state, so one that says Shift is up lets go of whatever Shift holds. Elsewhere nothing is done.
static var shift_can_stick := OS.get_name() == "Windows"
static var _shift_checked_frame := -1

static func heal_shift(event: InputEvent, sampler: Object, presentation: Object) -> void:
	var mods := event as InputEventWithModifiers
	if not shift_can_stick or mods == null or mods.shift_pressed:
		return
	var key := event as InputEventKey
	if key != null and (key.keycode == KEY_SHIFT or key.physical_keycode == KEY_SHIFT):
		return
	# A fast mouse sends many events a frame; one look is enough.
	if _shift_checked_frame == Engine.get_process_frames():
		return
	_shift_checked_frame = Engine.get_process_frames()
	if not _holds_shift(sampler, presentation):
		return
	# A release of the key itself, not of the actions: another key still holding the same action keeps it.
	var release := InputEventKey.new()
	release.keycode = KEY_SHIFT
	release.physical_keycode = KEY_SHIFT
	Input.parse_input_event(release)

static func _holds_shift(sampler: Object, presentation: Object) -> bool:
	if sampler != null:
		for role: String in sampler.actions:
			if _on_held_shift(sampler.actions[role]):
				return true
	if presentation != null and presentation.bindings != null:
		for row in presentation.bindings.rows:
			if _on_held_shift(row.get("action", "")):
				return true
	return false

static func _on_held_shift(raw: Variant) -> bool:
	var action := StringName(str(raw))
	if action == &"" or not InputMap.has_action(action) or not Input.is_action_pressed(action):
		return false
	for bound: InputEvent in InputMap.action_get_events(action):
		var key := bound as InputEventKey
		if key != null and (key.keycode == KEY_SHIFT or key.physical_keycode == KEY_SHIFT):
			return true
	return false

static func _release(raw: Variant) -> void:
	var action := StringName(str(raw))
	if action != &"" and InputMap.has_action(action) and Input.is_action_pressed(action):
		Input.action_release(action)

