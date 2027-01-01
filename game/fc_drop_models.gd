extends RefCounted

## Floor pickups: a points coin and a medical case built here, and the pack's earlier ammo box (`ammo_box.glb`).
## Each is centred on its origin; the box and case reach at most [constant HALF_HEIGHT] below it, since a map's
## pack is drawn at 2.2x and bobs 0.45 m over the floor, so anything taller sinks into it.

const FcPaths := preload("fc_paths.gd")

## Read when the first box is built (a drawing client does that under the load cover), not with the script: 3 MB with its textures.
const AMMO_SCENE := "res://assets/pickups/ammo_box.glb"
## The most an ammo box or a case may reach under its origin, and the box's width.
const HALF_HEIGHT := 0.13
const AMMO_WIDTH := 0.46
const COIN_RADIUS := 0.18


static func ammo() -> Node3D:
	var root := Node3D.new()
	var model := (load(FcPaths.rebase(AMMO_SCENE)) as PackedScene).instantiate() as Node3D
	var box := bounds(model)
	var fit := minf(HALF_HEIGHT * 2.0 / box.size.y, AMMO_WIDTH / maxf(box.size.x, box.size.z))
	model.scale = Vector3.ONE * fit
	model.position = -box.get_center() * fit
	root.add_child(model)
	return root


## A white case with a green cross on both faces, a lid seam, two latches and a handle.
static func health() -> Node3D:
	var root := Node3D.new()
	var shell := _paint(Color(0.86, 0.87, 0.84), 0.1, 0.45, 0.12)
	var green := _paint(Color(0.1, 0.72, 0.28), 0.0, 0.5, 0.45)
	var dark := _paint(Color(0.12, 0.13, 0.14), 0.3, 0.55, 0.0)
	var steel := _paint(Color(0.55, 0.57, 0.6), 0.8, 0.35, 0.0)
	_box(root, Vector3(0.4, 0.24, 0.15), Vector3.ZERO, shell)
	_box(root, Vector3(0.406, 0.01, 0.156), Vector3(0.0, 0.065, 0.0), dark)
	for face: float in [0.077, -0.077]:
		_box(root, Vector3(0.14, 0.048, 0.008), Vector3(0.0, -0.025, face), green)
		_box(root, Vector3(0.048, 0.14, 0.008), Vector3(0.0, -0.025, face), green)
	for side: float in [-0.12, 0.12]:
		_box(root, Vector3(0.035, 0.05, 0.168), Vector3(side, 0.065, 0.0), steel)
	for post: float in [-0.065, 0.065]:
		_box(root, Vector3(0.022, 0.04, 0.03), Vector3(post, 0.14, 0.0), dark)
	_box(root, Vector3(0.152, 0.022, 0.032), Vector3(0.0, 0.168, 0.0), dark)
	return root


## A gold coin with a raised rim and a star on each face.
static func point() -> Node3D:
	var root := Node3D.new()
	var field := _paint(Color(0.78, 0.55, 0.08), 0.85, 0.42, 0.18)
	var relief := _paint(Color(1.0, 0.82, 0.25), 0.85, 0.25, 0.35)
	var disc := CylinderMesh.new()
	disc.top_radius = COIN_RADIUS - 0.01
	disc.bottom_radius = COIN_RADIUS - 0.01
	disc.height = 0.036
	_part(root, disc, Vector3.ZERO, field).rotation.x = PI * 0.5
	var rim := TorusMesh.new()
	rim.inner_radius = COIN_RADIUS - 0.03
	rim.outer_radius = COIN_RADIUS
	rim.rings = 32
	rim.ring_segments = 8
	_part(root, rim, Vector3.ZERO, relief).rotation.x = PI * 0.5
	var star := _star(COIN_RADIUS * 0.62, COIN_RADIUS * 0.27, 0.014)
	_part(root, star, Vector3(0.0, 0.0, 0.018), relief)
	_part(root, star, Vector3(0.0, 0.0, -0.018), relief).rotation.y = PI
	return root


## The box around every mesh under [param node], in [param node]'s parent space.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
static func bounds(node: Node3D, xf := Transform3D.IDENTITY) -> AABB:
	var here := xf * node.transform
	var box := AABB()
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		box = here * (node as MeshInstance3D).mesh.get_aabb()
	for child: Node in node.get_children():
		if child is Node3D:
			var got := bounds(child as Node3D, here)
			if got.size != Vector3.ZERO:
				box = got if box.size == Vector3.ZERO else box.merge(got)
	return box


## A five-pointed star standing [param depth] out of the XY plane towards +Z, facing +Z.
static func _star(outer: float, inner: float, depth: float) -> ArrayMesh:
	var rim: PackedVector2Array = PackedVector2Array()
	for i in 10:
		var angle := PI * 0.5 - TAU * float(i) / 10.0
		rim.append(Vector2(cos(angle), sin(angle)) * (outer if i % 2 == 0 else inner))
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_smooth_group(-1)
	for i in 10:
		var a := rim[i]
		var b := rim[(i + 1) % 10]
		# Clockwise from the front is Godot's front face; the rim runs clockwise.
		tool.add_vertex(Vector3(0.0, 0.0, depth))
		tool.add_vertex(Vector3(a.x, a.y, 0.0))
		tool.add_vertex(Vector3(b.x, b.y, 0.0))
	tool.generate_normals()
	return tool.commit()


static func _paint(colour: Color, metallic: float, roughness: float, glow: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = colour
	material.metallic = metallic
	material.roughness = roughness
	if glow > 0.0:
		material.emission_enabled = true
		material.emission = colour * glow
	return material


static func _box(root: Node3D, size: Vector3, at: Vector3, material: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var _made := _part(root, mesh, at, material)


static func _part(root: Node3D, mesh: Mesh, at: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = material
	part.position = at
	root.add_child(part)
	return part
