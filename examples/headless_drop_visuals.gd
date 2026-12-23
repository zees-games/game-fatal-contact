extends Node

## What the pickups and rockets look like, checked without a frame: no pickup sinks into the floor at a map pack's size,
## none is a bare primitive, the ammo box is textured, a kill's drop lies on the floor, and a rocket's flame is at its tail.
## Run: [code]./game.sh test headless_drop_visuals[/code]

const FcDrops := preload("../game/fc_drops.gd")
const FcDropModels := preload("../game/fc_drop_models.gd")
const FcProjectileView := preload("../game/fc_projectile_view.gd")

## fc_drops' hover over the floor, its bob, and a map pack's scale.
const HOVER := 0.45
const BOB := 0.08
const PACK_SCALE := 2.2
## Clear air a drawn pickup keeps over the floor at the bottom of its bob.
const CLEARANCE := 0.03

var _checks := 0
var _failed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _check(condition: bool, what: String, detail: String = "") -> void:
	_checks += 1
	if not condition:
		_failed += 1
		print("  [FAIL] %s (%s)" % [what, detail])


func _run() -> void:
	_models()
	await _floor()
	_flames()
	print("drop_visuals: %d checks, %d failed" % [_checks, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _models() -> void:
	for kind: int in FcDrops.POOLED_KINDS:
		var model: Node3D = FcDrops._model(kind)
		var box := FcDropModels.bounds(model)
		var scale_of := 1.0 if kind == FcDrops.Kind.POINT else PACK_SCALE
		var low := HOVER - BOB + box.position.y * scale_of
		_check(low >= CLEARANCE, "pickup %d clears the floor" % kind, "lowest %.3f" % low)
		_check(box.size.x >= 0.3, "pickup %d is big enough to see" % kind, str(box.size))
		var meshes := model.find_children("*", "MeshInstance3D", true, false)
		if kind == FcDrops.Kind.AMMO:
			_check(meshes.any(_textured), "the ammo box is textured")
		else:
			_check(meshes.size() >= 4, "pickup %d is modelled, not a bare primitive" % kind, "%d meshes" % meshes.size())
		model.free()


func _textured(node: Node) -> bool:
	var mesh := (node as MeshInstance3D).mesh
	for i in mesh.get_surface_count():
		var material := mesh.surface_get_material(i) as BaseMaterial3D
		if material != null and material.albedo_texture != null:
			return true
	return false


func _slab(at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = at
	add_child(body)


## A body dying 3 m up, over a floor with a 0.4 m step beside it.
func _floor() -> void:
	_slab(Vector3(0.0, -0.5, 0.0), Vector3(40.0, 1.0, 40.0))
	_slab(Vector3(3.0, 0.2, 0.0), Vector3(4.0, 0.4, 40.0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	for mask: int in [1, 0]:
		var drops := FcDrops.new()
		add_child(drops)
		drops.points_per_kill = 8
		drops.setup(64)
		drops.floor_mask = mask
		var landed: Array[Vector3] = []
		drops.dropped.connect(func(_id: int, _kind: int, at: Vector3, _from: Vector3, _value: int) -> void: landed.append(at))
		var _made := drops.on_kill(Vector3(0.0, 3.0, 0.0), true, 1, 7)
		_check(landed.size() == 9, "eight points and a health pack dropped", str(landed.size()))
		for at: Vector3 in landed:
			var floor_at := 3.0 if mask == 0 else (0.4 if at.x >= 1.0 else 0.0)
			_check(absf(at.y - floor_at) < 0.01, "mask %d: a drop lies at %.1f" % [mask, floor_at], str(at))
		drops.queue_free()


func _flames() -> void:
	var view := FcProjectileView.new()
	add_child(view)
	for id: StringName in [&"launcher", &"quad_launcher"]:
		var node: Node3D = view._make(id, false)
		var missile := node.get_node_or_null(^"Missile") as Node3D
		var flame := node.get_node_or_null(^"Flame") as Node3D
		_check(missile != null and flame != null, "%s flies a missile with a flame" % id)
		if missile != null and flame != null:
			var tail := FcDropModels.bounds(missile).end.z
			_check(flame.position.z > tail - 0.01 and flame.position.z < tail + 0.05,
				"%s's flame is at its tail" % id, "flame %.3f tail %.3f" % [flame.position.z, tail])
		node.free()
