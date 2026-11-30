@tool
extends "fc_hud_overlays.gd"

## The HUD's ability tiles: slide, launch, dash and wall jump with their cooldowns, rebuilt each frame into reused rows.


## Whether the full-screen scope has taken the screen this frame (the pieces below have faded out), so the score strip, the portraits, the slot list and the kill feed give way to it.
var _scope_full := false


## The ability buttons from the followed player's movement state: slide, launch and dash
## with their cooldowns, and the wall jump with its jumps left in the air. Only the ones
## the server's rules turn on.
func present_abilities(state: GSFpsState, tunables: GSFpsTunables) -> void:
	if abilities == null:
		return
	# Two buffers of reused rows: the bar keeps the one it last took (and compares the next against it), so the rows
	# are written into the other and no array or row is allocated a frame.
	var buttons: Array[Dictionary] = _ability_rows_b if is_same(abilities.buttons, _ability_rows_a) else _ability_rows_a
	var count := 0
	if state != null and tunables != null:
		if tunables.slide_enabled:
			_button(buttons, count, &"slide", "Slide", state.slide_cooldown_left, tunables.slide_cooldown, state.is_sliding())
			count += 1
		if tunables.launch_enabled:
			_button(buttons, count, &"launch", "Launch", state.launch_cooldown_left, tunables.launch_cooldown, false)
			count += 1
		if tunables.dash_enabled:
			_button(buttons, count, &"dash", "Dash", state.dash_cooldown_left, tunables.dash_cooldown, false)
			count += 1
		if tunables.wall_jump_enabled:
			var b := _button(buttons, count, &"wall_jump", "Wall jump", 0.0, 0.0, state.is_wall_running())
			b["key"] = keys[&"jump"]
			b["pips_max"] = tunables.wall_jump_max_per_air
			b["pips"] = maxi(0, tunables.wall_jump_max_per_air - state.wall_jumps_in_air)
			count += 1
	buttons.resize(count)
	# The full-screen scope is the whole picture: the ability tiles would sit on its black surround.
	abilities.visible = not buttons.is_empty() and not _scope_full
	abilities.show_buttons(buttons)


## Fills row `index` of `rows` (grown with a new row the first time only) with one ability button and returns it.
func _button(rows: Array[Dictionary], index: int, id: StringName, label: String, left: float, total: float, active: bool) -> Dictionary:
	if index >= rows.size():
		rows.append({})  # perf-lint: allow alloc once per row a buffer ever holds
	var b := rows[index]
	b.clear()
	b["id"] = id
	b["label"] = label
	b["key"] = str(keys.get(id, ""))
	b["left"] = maxf(left, 0.0)
	b["total"] = total
	b["active"] = active
	b["icon"] = _ability_icon(id)
	return b


## The two row buffers [method present_abilities] alternates between.
var _ability_rows_a: Array[Dictionary] = []
var _ability_rows_b: Array[Dictionary] = []

## Each ability's icon, looked up once: the buttons are rebuilt every frame, the path is not.
var _ability_icons: Dictionary[StringName, Texture2D] = {}

func _ability_icon(id: StringName) -> Texture2D:
	if not _ability_icons.has(id):
		_load_ability_icon(id)
	return _ability_icons[id]


## Once per ability id (null when the icon is missing, so a miss is cached too).
func _load_ability_icon(id: StringName) -> void:
	_ability_icons[id] = FcHudGlance.ability_icon(id)
