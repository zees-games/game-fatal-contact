extends GSSnowCover
## Snow on an imported map. The base takes any unshaded material for a glow or a sky and leaves it bare, but an
## imported map's walls and ground are unshaded too: their light is baked. Those take snow; the rest is the base's.

const MAP_SHADER: Shader = preload("../maps/fc_bsp_lightmapped.gdshader")


func _init() -> void:
	snow_shaders = [MAP_SHADER]
