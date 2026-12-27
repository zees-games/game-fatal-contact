extends GSSnowCover
## Snow on an imported map. The base takes any unshaded material for a glow or a sky and leaves it bare, but an
## imported map's walls and ground are unshaded too: their light is baked. Those take snow; the rest is the base's.

const MAP_SHADER: Shader = preload("../maps/fc_bsp_lightmapped.gdshader")


func _holds_snow(shape: GeometryInstance3D, mesh: Mesh, surface: int) -> bool:
	var single := shape as MeshInstance3D
	if single != null and shape.material_override == null:
		var material := single.get_surface_override_material(surface)
		if material == null:
			material = mesh.surface_get_material(surface)
		var custom := material as ShaderMaterial
		if custom != null and custom.shader == MAP_SHADER:
			return mesh.surface_get_primitive_type(surface) == Mesh.PRIMITIVE_TRIANGLES if mesh is ArrayMesh else true
	return super(shape, mesh, surface)
