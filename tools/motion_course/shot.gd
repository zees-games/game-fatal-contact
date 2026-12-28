## What keeps live.gd's outside views clear: walls out of the camera's way and the looker's own body out of the picture.

## The looker's own first-person body (its legs) goes here, which the outside cameras leave out: it stood in their
## picture as a pair of legs with no torso.
const LOOKER_LAYER := 18
## The other bots, guns included, go here, which only the side camera leaves out: they stand in a row straight behind
## bot 1 from there, so their guns poked out past its body and read as a second, floating one.
const BEHIND_LAYER := 17


static func hide_bodies(client: Node, others: Array) -> void:
	for other: Variant in others:
		if other is Node:
			_put_behind(other)
	var me: Object = client.get("player")
	var body: Node = me.get(&"body_mesh") if me != null else null
	if body == null:
		return
	for mesh: VisualInstance3D in body.find_children("*", "VisualInstance3D", true, false):
		mesh.layers = 1 << (LOOKER_LAYER - 1)
	if body is VisualInstance3D:
		(body as VisualInstance3D).layers = 1 << (LOOKER_LAYER - 1)


## Moves everything [param other] draws to [constant BEHIND_LAYER]. Every frame: a weapon switch builds new meshes.
static func _put_behind(other: Node) -> void:
	for mesh: VisualInstance3D in other.find_children("*", "VisualInstance3D", true, false):
		mesh.layers = 1 << (BEHIND_LAYER - 1)


## The first of [param offsets] from [param feet] that the map leaves in sight of [param chest]; if none does, the first
## one pulled in until it is.
static func clear(client: Node, chest: Vector3, feet: Vector3, offsets: Array) -> Vector3:
	var combat: Object = (client.get("game") as Object).get("combat")
	var trace: GSTrace = combat.get("trace") if combat != null else null
	var first: Vector3 = offsets[0]
	if trace == null:
		return first
	for offset: Vector3 in offsets:
		if trace.line_of_sight(chest, feet + offset):
			return offset
	for scale: float in [0.75, 0.55, 0.4]:
		var pulled := chest - feet + (first - (chest - feet)) * scale
		if trace.line_of_sight(chest, feet + pulled):
			return pulled
	return first


## Puts the outside cameras round [param feet] on the course's [param spot]. [param into] is how many ticks of the
## segment [param segment] have run: a jump late in the death segment is the respawn, and the cameras stay on the body.
static func place(client: Node, cameras: Dictionary, feet: Vector3, spot: Dictionary, segment: String,
		into: float) -> void:
	var last: Array = client.get_meta(&"course_shot", ["", feet])
	if segment == "death" and last[0] == segment and into > 20.0 and feet.distance_to(last[1]) > 3.0:
		return
	client.set_meta(&"course_shot", [segment, feet])
	var ahead := Vector3.FORWARD.rotated(Vector3.UP, float(spot.yaw))
	# The side camera stands on the side away from the other bots (spaced along the spot's "step"), which puts them
	# behind the body: see BEHIND_LAYER.
	var away := -signf((spot.step as Vector3).dot(ahead.cross(Vector3.UP)))
	var side := ahead.cross(Vector3.UP) * (away if away != 0.0 else -1.0)
	var chest := feet + Vector3.UP * 1.0
	var right := ahead.cross(Vector3.UP)
	var beside := side * 3.6
	var offsets := {
		"front": [ahead * 3.4 + Vector3.UP * 1.3],
		# Closer on the same side first; the other side only when a wall leaves no room, as it mirrors the picture.
		# The other bots stand on that side and the wall trace does not see them: look down over their heads.
		"side": [beside + Vector3.UP * 1.1, beside * 0.65 + Vector3.UP * 1.1, -beside * 0.65 + Vector3.UP * 3.4,
				-beside * 0.45 + Vector3.UP * 3.0],
		"follow": [-ahead * 3.0 + right * 0.6 + Vector3.UP * 1.9],
	}
	for view: String in cameras:
		(cameras[view] as Camera3D).look_at_from_position(feet + clear(client, chest, feet, offsets[view]), chest)


static func warn_held(summary: Dictionary) -> void:
	for name: String in summary:
		var held := str((summary[name] as Dictionary).get("bot", {}).get("end_held", ""))
		# A thrown-out grenade leaves the hand on something else.
		if held != name.get_slice("/", 0) and name.get_slice("/", 1) != "fire":
			push_warning("motion_course: %s ended holding %s" % [name, held])
