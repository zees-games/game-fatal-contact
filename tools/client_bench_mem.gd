extends RefCounted
## The memory part of the client bench PERF line: resident memory from /proc, the engine counters and the
## textures reachable from the live tree (the engine does not list them to scripts).


static func collect_textures(n: Node, seen: Dictionary) -> void:
	var mats: Array = []
	if n is GeometryInstance3D:
		mats.append((n as GeometryInstance3D).material_override)
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			for si in (n as MeshInstance3D).mesh.get_surface_count():
				mats.append((n as MeshInstance3D).get_active_material(si))
	for m: Variant in mats:
		if m is BaseMaterial3D:
			for slot in BaseMaterial3D.TEXTURE_MAX:
				var t := (m as BaseMaterial3D).get_texture(slot)
				if t != null:
					seen[t.get_instance_id()] = t
		elif m is ShaderMaterial:
			for u in (m as ShaderMaterial).shader.get_shader_uniform_list() if (m as ShaderMaterial).shader != null else []:
				var v: Variant = (m as ShaderMaterial).get_shader_parameter(u.name)
				if v is Texture2D:
					seen[(v as Texture2D).get_instance_id()] = v
	if n is TextureRect and (n as TextureRect).texture != null:
		seen[(n as TextureRect).texture.get_instance_id()] = (n as TextureRect).texture
	if n is Sprite3D and (n as Sprite3D).texture != null:
		seen[(n as Sprite3D).texture.get_instance_id()] = (n as Sprite3D).texture
	for c in n.get_children():
		collect_textures(c, seen)


static func collect(root: Node) -> Dictionary:
	# Where the resident memory sits (MB): anonymous heap vs file-backed (pck, libs) from /proc, and the engine's own counters.
	var mem := {}
	var status := FileAccess.open("/proc/self/status", FileAccess.READ)
	while status != null and not status.eof_reached():
		var line := status.get_line()
		var key := line.get_slice(":", 0)
		if key in ["VmHWM", "VmRSS", "RssAnon", "RssFile", "RssShmem"]:
			var kb := int(line.get_slice(":", 1).strip_edges().get_slice(" ", 0))
			mem[key] = kb / 1024.0
	mem["static_mb"] = Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	mem["texture_mb"] = Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	mem["buffer_mb"] = Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0
	mem["video_mb"] = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
	# Textures reachable from the live tree (materials and canvas items), biggest by pixels, to see what the texture memory is made of.
	var seen := {}
	collect_textures(root, seen)
	var rows: Array = []
	var by_dir := {}
	for t: Texture2D in seen.values():
		var px := t.get_width() * t.get_height()
		var path := t.resource_path
		rows.append([px, "%s %dx%d %s" % [path if path != "" else str(t.get_class()), t.get_width(), t.get_height(), t.get_class()]])
		var dir := path.get_base_dir().get_slice("/", 2) + "/" + path.get_base_dir().get_slice("/", 3)
		by_dir[dir] = float(by_dir.get(dir, 0.0)) + px * 4.0 / 1048576.0
	rows.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])
	var top: Array = []
	for k in mini(15, rows.size()):
		top.append(rows[k][1])
	mem["textures"] = rows.size()
	mem["top_textures"] = top
	mem["tex_rgba8_mb_by_dir"] = by_dir
	mem["objects"] = Performance.get_monitor(Performance.OBJECT_COUNT)
	mem["resources"] = Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)
	mem["nodes"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	# Pipelines compiled so far by source: each one also holds driver memory outside the engine's static counter.
	mem["pipelines"] = {
		"mesh": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH),
		"surface": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE),
		"draw": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW),
		"specialization": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION),
	}
	return mem
