extends RefCounted
## The players' post-head pass in one gs-sim call (docs/native-server-tick.md): after the motor run,
## [code]GSSimServerTick.post_head[/code] answers volume skip, hitbox height scale and end feet for every row; a skip row whose
## state still stands on those feet takes gs-sim's short head (bit for bit: headless_post_head_parity).
## The parity counters and the verify switch are the body's ([code]FcPlayerBody.head_verify[/code], head_fast,
## head_checked, head_misses): it reads them on its own path.


## Rows gs-sim answered since the library was loaded, and those whose slot had not run.
static func counters(native: Object) -> Vector2i:
	if native == null:
		return Vector2i.ZERO
	var c: PackedInt64Array = native.counters()
	return Vector2i(c[7], c[8]) if c.size() > 8 else Vector2i.ZERO
