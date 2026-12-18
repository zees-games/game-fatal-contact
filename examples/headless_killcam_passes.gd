extends RefCounted

## Which view models still draw a gun: the kill-view suite's scene scans.


## The view models' wall passes that are on.
static func wall_passes(root: Node) -> Array[Node]:
	var out: Array[Node] = []
	for canvas in root.find_children("ViewOverlay", "CanvasLayer", true, false):
		if (canvas as CanvasLayer).visible and canvas.get_parent() is AwViewModel:
			out.append(canvas)
	return out


## Wall passes that are on for a view model not drawn on the screen's camera: each draws a ghost gun.
static func ghost_passes(root: Node) -> Array[String]:
	var out: Array[String] = []
	for canvas in wall_passes(root):
		var host := canvas.get_parent() as AwViewModel
		var camera := host.get_parent() as Camera3D
		if not host.is_visible_in_tree() or not host.can_process() or camera == null or not camera.current:
			out.append(str(host.get_path()))
	return out


## First-person guns shown under [param root].
static func shown_guns(root: Node) -> int:
	var n := 0
	for node in root.find_children("*", "Node3D", true, false):
		if node is AwViewModel and (node as AwViewModel).is_visible_in_tree() and (node as AwViewModel).equipped() != &"":
			n += 1
	return n
