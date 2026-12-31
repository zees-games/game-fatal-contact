extends RefCounted
## Lets go of every action the sampler and the binding table poll. A key released while another window has the keyboard (alt-tab, an OS dialog) sends
## no release event here, and every held input here is polled each tick: without this a Shift or Duck let go elsewhere would still read as held on
## return, which is a stuck sprint. The native client handles Shift recovery before GUI input.

static func release_all(sampler: Object, presentation: Object) -> void:
	if sampler != null:
		for role: String in sampler.actions:
			_release(sampler.actions[role])
	if presentation != null and presentation.bindings != null:
		for row in presentation.bindings.rows:
			_release(row.get("action", ""))


## A Shift released during the same frame as a press can arrive in reverse order on Windows.
static var shift_can_stick := OS.get_name() == "Windows"
static var _shift_checked_frame := -1

static func _release(raw: Variant) -> void:
	var action := StringName(str(raw))
	if action != &"" and InputMap.has_action(action) and Input.is_action_pressed(action):
		Input.action_release(action)

