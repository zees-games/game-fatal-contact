extends SceneTree

## The real solo client (res://game/fc.tscn) with bots in a free-for-all or a team match, a frame of a bot close up and a
## line per bot (team, body drawn, upright, visible): the visual judge's check that the operators are drawn, upright and textured.
## `tools/screenshot.sh --bot-bodies [ffa|tdm] [out.png]`; needs a renderer (xvfb-run or a GPU box).


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if args.size() > 0 and not args[0].begins_with("--") else "ffa"
	var out := args[1] if args.size() > 1 and not args[1].begins_with("--") else "screenshots/bot_bodies_%s.png" % mode
	var scene := (load("res://game/fc.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	for f in 90:
		await process_frame
	var asked: Variant = await scene.call(&"change_from_menu", StringName("mode:" + mode))
	print("bot_bodies_shot: mode %s -> %s" % [mode, str((asked as Object).get(&"ok")) if asked is Object else str(asked)])
	for f in 240:
		await process_frame
	var bad := 0
	var seen: Array = []
	var bots: Dictionary = scene.get(&"_bots")
	for bot_id: int in bots:
		var p: Variant = bots[bot_id]
		if p == null:
			continue
		var figure: Node3D = p.get(&"figure")
		var mesh: Node3D = p.get(&"body_mesh")
		var up := figure.global_transform.basis.y.y if figure != null else -2.0
		var shown: bool = mesh != null and mesh.is_visible_in_tree()
		var wear: String = str(p.get(&"_team_worn"))
		print("bot_bodies_shot: bot %d team %d alive %s wear '%s' figure %s upright %.2f visible %s" % [bot_id, int(p.get(&"team")), str(p.call(&"is_alive")), wear, str(figure != null), up, str(shown)])
		if p.call(&"is_alive") and (figure == null or up < 0.9 or not shown):
			bad += 1
		seen.append(p)
	if not seen.is_empty():
		var p: Node3D = seen[0]
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.global_position = p.global_position + Vector3(2.5, 1.7, 2.5)
		cam.look_at(p.global_position + Vector3(0, 1.0, 0))
		scene.process_mode = Node.PROCESS_MODE_DISABLED  # the client's own camera is rewritten every frame
		cam.current = true
	for f in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out.get_base_dir()))
	var err := root.get_texture().get_image().save_png(out)
	print("bot_bodies_shot: saved %s (%s) bots=%d bad=%d" % [out, error_string(err), seen.size(), bad])
	quit(0 if err == OK and bad == 0 and not seen.is_empty() else 1)

