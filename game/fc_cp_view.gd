extends Node3D

## A holographic marker over each control point, seen through walls, in its owner's colour with the point's number and
## the capture's progress, on a thread of light from the point. It lives under the objectives node and is kept up by the
## HUD's slow refresh ([method follow]), never per frame; the shaders animate themselves.

const FcFlagView := preload("fc_flag_view.gd")
const FcControlPoints := preload("fc_control_points.gd")
const EMBLEM := preload("fc_cp_world.gdshader")
const BEAM := preload("fc_cp_beam.gdshader")

const NODE_NAME := "CpView"
## The marker's centre above the point's origin, metres.
const HEIGHT := 3.0
## The emblem's side as a share of the depth it stands at (so it holds its size on screen).
const SIZE := 0.118
const NEUTRAL := Color(0.62, 0.86, 0.95)
const LABEL_FONT := 42
const LABEL_PIXEL := 0.0009

## The line the markers stand on, and per point [mesh, label, emblem material, beam material, state as last shown].
var _line: Array[GSObjective] = []
var _marks: Array[Array] = []


## Makes, updates or removes the markers under [param objectives] as its layout says.
# hot-script: HUD slow refresh; a control point game compares a handful of rows, any other one name.
static func follow(objectives: Node) -> void:
	if objectives == null:
		return
	var view := objectives.get_node_or_null(NODE_NAME)  # perf-lint: allow node_lookup off the frame path, ten times a second
	if objectives.get(&"layout") != &"cp" or objectives.get(&"manager") == null:  # perf-lint: allow dynamic_call objectives is any mode's node; off the frame path
		if view != null:
			view.name = "CpViewGone"
			view.queue_free()
		return
	if view == null:
		view = (load("res://game/fc_cp_view.gd") as GDScript).new()  # perf-lint: allow alloc once a match
		view.name = NODE_NAME
		objectives.add_child(view)
	view.present(objectives.get(&"manager"))  # perf-lint: allow dynamic_call off the frame path


## Rebuilds the markers when the line's points are new (a new map), and repaints those whose state changed.
# hot-script: with [method follow].
func present(manager: GSObjectiveManager) -> void:
	var line := FcControlPoints.line_of(manager)
	if line != _line:
		_build(line)
	for i in _marks.size():
		var obj := _line[i]
		var state := Vector3(obj.owner_team, obj.progressing_team(), obj.progress())
		if state != _marks[i][4]:
			_marks[i][4] = state
			_paint(_marks[i], state)


# hot-script: a new map or a new match only.
func _build(line: Array[GSObjective]) -> void:
	for mark in _marks:
		(mark[0] as Node).queue_free()
	_marks.clear()
	_line = line
	var quad := QuadMesh.new()  # perf-lint: allow alloc only on a new line
	quad.size = Vector2(SIZE, SIZE)
	var thread := QuadMesh.new()  # perf-lint: allow alloc only on a new line
	thread.size = Vector2(0.45, HEIGHT)
	for obj in line:
		var emblem := ShaderMaterial.new()  # perf-lint: allow alloc only on a new line
		emblem.shader = EMBLEM
		emblem.render_priority = 9
		var light := ShaderMaterial.new()  # perf-lint: allow alloc only on a new line
		light.shader = BEAM
		var mesh := _quad(quad, emblem)
		mesh.position = obj.def.area.centre + Vector3.UP * HEIGHT
		mesh.extra_cull_margin = 16384.0  # its size on screen comes from the shader
		var beam := _quad(thread, light)
		beam.position = Vector3.DOWN * HEIGHT * 0.5
		mesh.add_child(beam)
		var label := Label3D.new()  # perf-lint: allow alloc only on a new line
		label.text = obj.def.label
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.fixed_size = true
		label.pixel_size = LABEL_PIXEL
		label.font_size = LABEL_FONT
		label.outline_size = 10
		label.outline_modulate = Color(0.0, 0.03, 0.08, 0.85)
		label.render_priority = 11
		label.outline_render_priority = 10
		mesh.add_child(label)
		add_child(mesh)
		_marks.append([mesh, label, emblem, light, Vector3(-1.0, 0.0, 0.0)])


# hot-script: a new line only.
static func _quad(shape: QuadMesh, look: ShaderMaterial) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()  # perf-lint: allow alloc only on a new line
	mesh.mesh = shape
	mesh.material_override = look
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mesh


# hot-script: a point changed hands or its capture moved.
func _paint(mark: Array, state: Vector3) -> void:  # perf-lint: allow untyped_array one marker's mixed row
	var colour := FcFlagView.color_of(int(state.x)) if state.x > 0.0 else NEUTRAL
	(mark[1] as Label3D).modulate = colour.lightened(0.6)
	var emblem := mark[2] as ShaderMaterial
	emblem.set_shader_parameter(&"tint", colour)
	emblem.set_shader_parameter(&"capture_tint", FcFlagView.color_of(int(state.y)) if state.y > 0.0 else colour)
	emblem.set_shader_parameter(&"progress", state.z if state.y > 0.0 else 0.0)
	(mark[3] as ShaderMaterial).set_shader_parameter(&"tint", colour)
