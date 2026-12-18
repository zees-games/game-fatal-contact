## The `cl_view_overlay_idle_sec` client var: how long a view-model overlay port (AwViewOverlay, a transparent screen-size SubViewport
## per hands, kill view and killcam) stays at full size once it is off. Each full-size port holds 90-240 MB of GPU texture memory
## (the soak's tex_mb sawtooth, see tools/viewport_mem.sh), so a short hold keeps fewer of them alive at once.
extends RefCounted

## Seconds an idle port keeps its full size; the addon's own default is 4.
const DEFAULT_IDLE_SEC := 1.0
## fc_weapons API level that has the port's post-effect strip, port cap and picture size (AwViewOverlay.strip_post_fx and the rest).
const PORT_LEVEL := 70
const FcNewerApi := preload("fc_newer_api.gd")
## Full-size ports at once: the hands, the kill view's rig, the killcam's: three are live together at most, the rest idle.
const DEFAULT_MAX_PORTS := 3
## Kill-view rigs draw their wall-free pass at this fraction of the picture (1 = as the hands do).
static var killview_scale: float = 1.0


## Registers it on [param local] (the client console) and applies the default.
static func add_vars(local: GSConsoleLocal) -> void:
	AwViewOverlay.release_idle_sec = DEFAULT_IDLE_SEC
	local.add_var(&"cl_view_overlay_idle_sec",
		"Seconds an idle view-model overlay port keeps its screen size before it shrinks to 1x1 and frees its GPU memory (about 90-240 MB each at 1080p); 0 = never shrink",
		func() -> Variant: return AwViewOverlay.release_idle_sec,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_view_overlay_idle_sec takes seconds, 0 or more")
			AwViewOverlay.release_idle_sec = text.to_float()
			return GSResult.success(AwViewOverlay.release_idle_sec))


	# The three memory levers of the port (1080p, MSAA 4x: 244 MB with glow/SSAO/SSR, 161 MB without, 42 MB with no MSAA). Each
	# reaches an addon that has them (fc_weapons level 70); an older shell keeps the old behaviour and the vars read 0 or the default.
	_add_port_var(local, &"cl_view_overlay_strip_fx", "1 = the gun pass drops glow, SSAO and SSR from its copy of the world environment (-80 MB a port at 1080p, the gun on a clear background looks the same); 0 = the old full copy",
		&"strip_post_fx", true, true)
	_add_port_var(local, &"cl_view_overlay_max_ports", "Most view-model overlay ports holding a full-size render target at once (the hands, kill view, killcam); an idle one gives up its target first; 0 = no limit",
		&"max_full_ports", DEFAULT_MAX_PORTS, false)
	_add_port_var(local, &"cl_view_overlay_picture", "1 = a port is sized to the viewport's 3D picture (its render scale), not the window; 0 = the window's size",
		&"size_to_picture", true, true)
	local.add_var(&"cl_killview_overlay_scale",
		"Kill-view hands' wall-free pass as a fraction (0.25-1) of the picture; 1 = full size, as before. Applies to the next kill view",
		func() -> Variant: return killview_scale,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_float() or text.to_float() < 0.25 or text.to_float() > 1.0:
				return GSResult.fail(GSError.CODE_INVALID, "cl_killview_overlay_scale takes 0.25 to 1")
			killview_scale = text.to_float()
			return GSResult.success(killview_scale))


## True when this build's fc_weapons has the port levers.
static func has_port_levers() -> bool:
	return GSAddonApi.build_level("fc_weapons") >= PORT_LEVEL


## Sets the port levers to the pre-level-70 behavior (strip_fx off, no cap, window-size target); returns a line saying what happened.
static func set_old_port_levers() -> String:
	var script: Script = FcNewerApi.script_of(&"AwViewOverlay") if has_port_levers() else null
	if script == null:
		return "no AwViewOverlay lever script (fc_weapons below %d)" % PORT_LEVEL
	script.set(&"strip_post_fx", false)
	script.set(&"max_full_ports", 0)
	script.set(&"size_to_picture", false)
	return "strip_fx false, max_ports 0, picture false"


## Two frames late (so it wins over the console defaults), sets the old port levers and reports through [param say].
static func old_port_levers_later(tree: SceneTree, say: Callable) -> void:
	await tree.process_frame
	await tree.process_frame
	say.call("view overlay levers at the old behavior: %s" % set_old_port_levers())


## One addon static (reached by name, so a shell with an older fc_weapons still parses) as a console var; [param is_bool] reads 0/1.
static func _add_port_var(local: GSConsoleLocal, id: StringName, help: String, field: StringName, default: Variant, is_bool: bool) -> void:
	var script: Script = FcNewerApi.script_of(&"AwViewOverlay") if has_port_levers() else null
	if script != null:
		script.set(field, default)
	local.add_var(id, help,
		func() -> Variant:
			if script == null:
				return default
			var now: Variant = script.get(field)
			return (1 if now else 0) if is_bool else now,
		func(v: Variant) -> Variant:
			var text := str(v).strip_edges()
			if not text.is_valid_int() or text.to_int() < 0:
				return GSResult.fail(GSError.CODE_INVALID, "%s takes a whole number, 0 or more" % id)
			if script == null:
				return GSResult.fail(GSError.CODE_INVALID, "%s needs fc_weapons level %d" % [id, PORT_LEVEL])
			script.set(field, (text.to_int() != 0) if is_bool else text.to_int())
			return GSResult.success(text.to_int()))
