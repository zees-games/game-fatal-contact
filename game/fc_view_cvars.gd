## The `cl_view_overlay_idle_sec` client var: how long a view-model overlay port (AwViewOverlay, a transparent screen-size SubViewport
## per hands, kill view and killcam) stays at full size once it is off. Each full-size port holds 90-240 MB of GPU texture memory
## (the soak's tex_mb sawtooth, see tools/viewport_mem.sh), so a short hold keeps fewer of them alive at once.
extends RefCounted

## Seconds an idle port keeps its full size; the addon's own default is 4.
const DEFAULT_IDLE_SEC := 1.0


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
