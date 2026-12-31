extends "fc_attach_studio_state.gd"
## The attachments screen (docs/client.md, the Attachments key): the gun in hand large in its own little studio, a chip per mount on a leader line to its socket, the choices of the chosen mount in a column on the right and six stat bars at the bottom left.
## Moving onto a choice (mouse, keys or pad) dresses the studio's gun with it and slides the bars to what it would do; a press asks for it through [signal requested]. Like GSWeaponAttachMenu it changes nothing itself: the panel sends the request and calls [method show_fitting] with the server's answer.
## Everything but the 3D studio is drawn in two `_draw` passes: about ten nodes beside the model, nothing rebuilt per pick.

var _studio_lines: Array = []
const Port := preload("fc_attach_studio_port.gd")


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	_font = ThemeDB.fallback_font
	var bold := FontVariation.new()
	bold.base_font = _font
	bold.variation_embolden = 0.8
	_font_bold = bold
	for _i in STATS.size():
		_bars_now.append(0.0)
		_bars_then.append(0.0)
		_bars_now_to.append(0.0)
		_bars_then_to.append(0.0)


func _ready() -> void:
	_port_box = SubViewportContainer.new()
	_port_box.name = "Studio"
	_port_box.stretch = true
	_port_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_port_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_port_box)
	_port = SubViewport.new()
	_port.own_world_3d = true
	_port.transparent_bg = true
	_port.msaa_3d = Viewport.MSAA_4X
	_port.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_port_box.add_child(_port)
	visibility_changed.connect(Port.follow.bind(self, _port_box, _port))
	Port.follow(self, _port_box, _port)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_CLEAR_COLOR
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.58, 0.66)
	env.environment.ambient_light_energy = 1.4
	env.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	# Metal reflects its surroundings, and a flat ambient colour gives it nothing to reflect, so the steel guns (the
	# marksman, the rifle's receiver) read dark. A soft studio sky, never drawn (the background stays clear), is what they mirror.
	var sky_material := ProceduralSkyMaterial.new()
	sky_material.sky_top_color = Color(0.78, 0.82, 0.9)
	sky_material.sky_horizon_color = Color(0.62, 0.64, 0.68)
	sky_material.ground_horizon_color = Color(0.34, 0.35, 0.38)
	sky_material.ground_bottom_color = Color(0.16, 0.17, 0.19)
	sky_material.sun_angle_max = 0.0
	env.environment.sky = Sky.new()
	env.environment.sky.sky_material = sky_material
	env.environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_port.add_child(env)
	_pivot = Node3D.new()
	_port.add_child(_pivot)
	_camera = Camera3D.new()
	_camera.fov = 30.0
	_camera.near = 0.01
	_camera.far = 50.0
	_port.add_child(_camera)
	# Lights ride on the camera, so spinning the gun shows it lit the same way from every side.
	for row: Array in [[Vector3(-40, -35, 0), 2.2, Color(1.0, 0.96, 0.9)], [Vector3(-10, 60, 0), 0.5, Color(0.7, 0.8, 1.0)], [Vector3(25, 160, 0), 1.1, Color(1.0, 0.85, 0.6)]]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = row[0]
		light.light_energy = row[1]
		light.light_color = row[2]
		light.shadow_enabled = false
		_camera.add_child(light)
	_camera.current = true
	_overlay = Control.new()
	_overlay.name = "Overlay"
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_overlay)
	_overlay.draw.connect(_draw_overlay)
	set_process(false)


## Fills the screen for [param base] (the catalogue definition, unfitted) and its [param fitting]; [param peers] are the
## guns the stat bars are measured against (every gun in the catalogue).
func open(catalogue: GSWeaponAttachments, base: GSWeaponDef, fitting: GSWeaponFitting, peers: Array[GSWeaponDef] = []) -> void:
	var same_gun := _model != null and _base != null and base != null and _base.id == base.id
	_catalogue = catalogue
	_base = base
	_peers = peers
	_choices = catalogue.choices_for(base)
	_mounts.clear()
	for m: StringName in AwAttachmentSockets.MOUNTS:
		if _choices.has(m):
			_mounts.append(m)
	for m: StringName in _choices.keys():
		if not _mounts.has(m):
			_mounts.append(m)
	_pending.clear()
	_shown = [&"", &""]
	if not same_gun:
		_build_model()
		_slot = 0
		_yaw_to = -0.45
		_yaw = _yaw_to + 0.9
		_pitch_to = -0.16
		_pitch = _pitch_to
		_user_zoom = 1.0
		_fit = 1.0
		_lift = 0.0
	_open_t = 0.0
	show_fitting(fitting)
	_pick_slot(_slot, true)
	show()
	grab_focus()
	set_process(true)


## Hides the screen; the gun stays built for the next open on the same gun.
func close() -> void:
	hide()
	set_process(false)
	_dragging = false


## Takes [param fitting] (the server's answer, or the replicated one) without rebuilding anything: the rows, chips, gun and
## bars follow it in place.
func show_fitting(fitting: GSWeaponFitting) -> void:
	_fitting = fitting
	for m: StringName in _pending.keys():
		if fitting.attachment_on(m) == _pending[m]:
			_pending.erase(m)
	_redress()
	_measure()


## Shows [param id] on [param mount] on the studio's gun and in the bars, as moving onto its row does.
func preview(mount: StringName, id: StringName) -> void:
	var at := _mounts.find(mount)
	if at < 0:
		return
	if at != _slot:
		_pick_slot(at, false)
	var row := _options().find(id)
	if row >= 0:
		_set_row(row)


## The choices of the chosen mount, "nothing" first.
func _options() -> Array[StringName]:
	_option_list.clear()
	_option_list.append(&"")
	if _slot < _mounts.size():
		for id: StringName in _choices.get(_mounts[_slot], []):
			_option_list.append(id)
	return _option_list


func _mount() -> StringName:
	return _mounts[_slot] if _slot < _mounts.size() else &""


func _pick_slot(index: int, keep_row: bool) -> void:
	if _mounts.is_empty():
		return
	index = posmod(index, _mounts.size())
	if index != _slot or not keep_row:
		_slot_t = 0.0
	_slot = index
	var on := _fitting.attachment_on(_mount()) if _fitting != null else &""
	_set_row(maxi(0, _options().find(on)))


func _set_row(row: int) -> void:
	var options := _options()
	_row = clampi(row, 0, options.size() - 1)
	var id: StringName = options[_row]
	_shown = [_mount(), id]
	_redress()
	_measure()
	_aim_camera()


## The fitting the studio shows: the real one with the row under the cursor put on.
func _shown_fitting() -> GSWeaponFitting:
	if _fitting == null:
		return null
	if _shown[0] == &"" or _fitting.attachment_on(_shown[0]) == _shown[1]:
		return _fitting
	var res := _catalogue.toggle(_base, _fitting.duplicate_fitting(), _shown[0], _shown[1])
	return res.value if res.ok else _fitting


func _build_model() -> void:
	if _model != null:
		Dress.clear(_dress)
		_model.queue_free()
		_model = null
	_dress = {}
	_art = AwWeaponArtTable.get_art(_base.id)
	if _art == null:
		return
	_model = AwModelCache.instantiate(_art.model_path)
	if _model == null:
		return
	_pivot.add_child(_model)
	var forward := _art.model_forward.normalized()
	if forward.is_equal_approx(Vector3.LEFT):
		_model.basis = Basis(Vector3.UP, PI)
	elif not forward.is_equal_approx(Vector3.RIGHT):
		_model.basis = Basis(Quaternion(forward, Vector3.RIGHT))
	_box = Transform3D(_model.basis, Vector3.ZERO) * AwModelCache.bounds(_art.model_path)
	_model.position = -_box.get_center()
	_box.position -= _box.get_center()
	AwAttachmentSockets.ensure(_model)
	_focus = Vector3.ZERO
	_focus_to = Vector3.ZERO


func _redress() -> void:
	if _model == null or _art == null:
		return
	_dress = Dress.apply(_model, _shown_fitting(), _art.model_forward, _dress)


## Leans the camera toward the chosen mount's socket and closes in a little.
func _aim_camera() -> void:
	var socket := _socket(_mount())
	_focus_to = Vector3.ZERO
	_zoom_to = _user_zoom
	if socket != null and _pivot.is_inside_tree():
		_focus_to = _pivot.global_transform.affine_inverse() * socket.global_position * 0.3
		_zoom_to = _user_zoom * 0.88


func _socket(mount: StringName) -> Node3D:
	if _model == null or mount == &"":
		return null
	return _model.find_child(String(AwAttachmentArt.socket_name(mount)), true, false) as Node3D


# stats

## The six bar values (0..1) of [param def] against the catalogue.
func _scores(def: GSWeaponDef) -> Array[float]:
	var out: Array[float] = []
	for row: Array in STATS:
		out.append(_score(row[1], def))
	return out


func _raw(stat: StringName, def: GSWeaponDef) -> float:
	var t: Object = def.tuning
	match stat:
		&"damage":
			return _num(t, &"damage") * maxf(1.0, _num(t, &"pellets"))
		&"accuracy":
			return _num(t, &"spread")
		&"recoil":
			return _num(t, &"recoil_pitch") + _num(t, &"recoil_yaw")
		&"range":
			return maxf(_num(t, &"falloff_start"), _num(t, &"max_range"))
		&"handling":
			return _num(t, &"spread_moving") + _num(def, &"reload_ticks") / 64.0
		&"ammo":
			return _num(def, &"magazine")
	return 0.0


static func _num(o: Object, field: StringName) -> float:
	if o == null:
		return 0.0
	var v: Variant = o.get(field)
	return float(v) if v is float or v is int else 0.0


func _score(stat: StringName, def: GSWeaponDef) -> float:
	var lo := INF
	var hi := -INF
	for peer in _peers:
		if peer == null or peer.tuning == null:
			continue
		var v := _raw(stat, peer)
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var v := _raw(stat, def)
	lo = minf(lo, v)
	hi = maxf(hi, v)
	if hi - lo < 0.000001:
		return 0.6
	var f := clampf((v - lo) / (hi - lo), 0.0, 1.0)
	if stat in [&"accuracy", &"recoil", &"handling"]:
		# Less is better and zero is the best there is: measured from zero, so a cut on the best gun still shows.
		f = 1.0 - clampf(v / hi, 0.0, 1.0) if hi > 0.0 else 1.0
		f = pow(f, 2.0)
	# Range and magazine run over two orders of magnitude; a square root keeps a pistol's bar visible beside an LMG's.
	if stat in [&"ammo", &"range", &"damage"]:
		f = sqrt(f)
	return 0.08 + 0.92 * f


func _measure() -> void:
	if _catalogue == null or _base == null or _fitting == null:
		return
	var now := _catalogue.apply(_base, _fitting)
	var then := _catalogue.apply(_base, _shown_fitting())
	if not now.ok or not then.ok:
		return
	_bars_now_to = _scores(now.value)
	_bars_then_to = _scores(then.value)
	_studio_lines = _delta_lines()
	var zoom := float(AwAttachmentArt.of(_shown[1]).get("zoom", 0.0)) if _shown[1] != &"" else 0.0
	if zoom > 0.0 and _shown[0] == _mount():
		_studio_lines.push_front(["Aim zoom", _zoom_text(zoom), true])


## "Vertical recoil −25%" lines for what the shown row changes against the fitting, best first.
func _delta_lines() -> Array:
	var out: Array = []
	if _catalogue == null or _shown_fitting() == _fitting:
		return out
	var now := _catalogue.apply(_base, _fitting)
	var then := _catalogue.apply(_base, _shown_fitting())
	if not now.ok or not then.ok:
		return out
	var delta := GSWeaponAttachments.stat_delta(now.value, then.value)
	for field: String in delta.keys():
		if field.begins_with(GSWeaponAttachment.PARAMS_PREFIX):
			continue
		var pair: Array = delta[field]
		var a := float(pair[0])
		var b := float(pair[1])
		var look: Array = FIELDS.get(field, [field.capitalize(), false])
		var text := "%+d%%" % roundi((b - a) / absf(a) * 100.0) if absf(a) > 0.000001 else "%+.2f" % (b - a)
		var better := (b < a) == bool(look[1])
		out.append([String(look[0]), text, better])
	out.sort_custom(func(x: Array, y: Array) -> bool: return x[2] and not y[2])
	return out


func _name_of(id: StringName) -> String:
	if id == &"":
		return "None"
	var att := _catalogue.get_attachment(id) if _catalogue != null else null
	return att.display_name if att != null and att.display_name != "" else String(id).capitalize()


# frame

func _ui() -> float:
	return size.y / 900.0


## A font size at this scale, never below one pixel: a tiny window (a headless run) would
## otherwise ask the text server for a zero size, which is an engine error.
func _px(points: float, u: float) -> int:
	return maxi(1, roundi(points * u))


func _column_rect() -> Rect2:
	var u := _ui()
	return Rect2(Vector2(size.x - 548.0 * u, 112.0 * u), Vector2(500.0 * u, size.y * 0.69 - 112.0 * u))


func _row_rect(i: int) -> Rect2:
	var u := _ui()
	var col := _column_rect()
	return Rect2(col.position + Vector2(0, 74.0 * u + i * 60.0 * u), Vector2(col.size.x, 52.0 * u))


func _stats_rect() -> Rect2:
	var u := _ui()
	return Rect2(Vector2(40.0 * u, size.y * 0.635), Vector2(440.0 * u, size.y * 0.835 - size.y * 0.635))


# drawing

## "6x" for a 6x scope, "1.3x" for a holographic sight.
static func _zoom_text(zoom: float) -> String:
	var times := 1.0 / zoom
	return "%dx" % roundi(times) if absf(times - roundf(times)) < 0.15 else "%.1fx" % times


# input
