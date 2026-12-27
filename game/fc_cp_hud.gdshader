shader_type canvas_item;
render_mode unshaded;

#include "res://game/fc_cp_holo.gdshaderinc"

void fragment() {
	COLOR = holo_emblem(UV * 2.0 - 1.0, TIME);
}
