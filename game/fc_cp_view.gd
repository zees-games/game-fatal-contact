extends Node3D

## A marker over each control point, seen through walls with the team-mate glow (gs-ui's GSTeamGlow), in its owner's colour,
## with the point's number. It lives under the objectives node and is kept up by the HUD's slow refresh ([method follow]),
## never per frame; materials change only when a point changes hands.

const FcNewerApi := preload("fc_newer_api.gd")
const FcBodyGlow := preload("fc_body_glow.gd")
const FcFlagView := preload("fc_flag_view.gd")
const FcControlPoints := preload("fc_control_points.gd")

const NODE_NAME := "CpView"
## The marker's centre above the point's origin, metres.
const HEIGHT := 3.0
const SIZE := Vector2(1.0, 1.4)
const NEUTRAL := Color(0.85, 0.85, 0.85)
const LABEL_FONT := 28
const LABEL_PIXEL := 0.0009

## The line the markers stand on, and per point [mesh, label, owner as last shown].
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


## Rebuilds the markers when the line's points are new (a new map), and repaints those that changed hands.
# hot-script: with [method follow].
func present(manager: GSObjectiveManager) -> void:
	var line := FcControlPoints.line_of(manager)
	if line != _line:
		_build(line)
	for i in _marks.size():
		var mark := _marks[i]
		var owner: int = _line[i].owner_team
		if owner != mark[2]:
			mark[2] = owner
			_paint(mark[0], mark[1], FcFlagView.color_of(owner) if owner > 0 else NEUTRAL)


# hot-script: a new map or a new match only.
func _build(line: Array[GSObjective]) -> void:
	for mark in _marks:
		(mark[0] as Node).queue_free()
	_marks.clear()
	_line = line
	var shape := SphereMesh.new()  # perf-lint: allow alloc only on a new line
	shape.radius = SIZE.x * 0.5
	shape.height = SIZE.y
	shape.radial_segments = 4
	shape.rings = 1
	for obj in line:
		var mesh := MeshInstance3D.new()  # perf-lint: allow alloc only on a new line
		mesh.mesh = shape
		mesh.position = obj.def.area.centre + Vector3.UP * HEIGHT
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var label := Label3D.new()  # perf-lint: allow alloc only on a new line
		label.text = obj.def.label
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.fixed_size = true
		label.pixel_size = LABEL_PIXEL
		label.font_size = LABEL_FONT
		label.outline_size = 8
		label.outline_modulate = Color(0, 0, 0, 0.6)
		label.render_priority = 10
		label.position = Vector3.UP * (SIZE.y * 0.5 + 0.5)
		mesh.add_child(label)
		add_child(mesh)
		_marks.append([mesh, label, -1])


# hot-script: a point changed hands.
func _paint(mesh: MeshInstance3D, label: Label3D, colour: Color) -> void:
	var fill := StandardMaterial3D.new()  # perf-lint: allow alloc only on a change
	fill.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fill.albedo_color = Color(colour, 0.55)
	mesh.material_override = fill
	label.modulate = colour.lightened(0.45)
	if GSAddonApi.build_level("gs_ui") >= FcBodyGlow.GLOW_LEVEL:
		# The glow leaves a mesh wearing another overlay alone, and only swaps its own.
		FcNewerApi.call_static(&"GSTeamGlow", &"apply", [mesh, colour, true])  # perf-lint: allow alloc only on a change
