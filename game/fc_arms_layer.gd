extends RefCounted
## Keeps a first-person arm rig on its gun's render layer, in the live view and the kill view alike. Near a wall
## AwViewOverlay draws only that layer over the world, so arms left on layer 1 stay behind the wall and the gun floats
## with no hands. A rebuild makes new meshes on layer 1, so the layer is set again after each one.

var _rig := 0
var _look: GSHumanoidLook = null
var _layer := -1
var _built := false


## Puts [param arms] on [param model]'s view layer when either changed since the last call.
func follow(arms: GSPlayerViewArms, model: AwViewModel) -> void:
	if arms == null or model == null:
		return
	var built := not arms.building()
	var rig := arms.get_instance_id()
	if rig == _rig and arms.look == _look and model.view_layer == _layer and built == _built:
		return
	_rig = rig
	_look = arms.look
	_layer = model.view_layer
	_built = built
	put_meshes(arms, _layer)


## Puts every mesh under [param node] on render [param layer] alone (0 leaves them as they are).
static func put_meshes(node: Node, layer: int) -> void:
	if node == null or layer <= 0:
		return
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = 1 << (layer - 1)
	for child: Node in node.get_children():
		put_meshes(child, layer)
