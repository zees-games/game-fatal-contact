extends RefCounted
## The players' post-head pass in one gs-sim call (docs/native-server-tick.md): after the motor run,
## [code]GSSimServerTick.post_head[/code] answers volume skip, hitbox height scale and end feet for every row; a skip row whose
## state still stands on those feet takes [code]FcPlayerBody._post_head_fast[/code] (bit for bit: headless_post_head_parity).

const FcPlayerBody := preload("fc_player_sim.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")

## The parity counters and the verify switch are the body's ([code]FcPlayerBody.head_verify[/code], head_fast,
## head_checked, head_misses): it reads them on its own path, and the body does not preload this pass.
## Floats per row in (gs_sim_players::post_head IN).
const IN := 3


## Answers this tick's motor rows ([param rows] >= 0, by roster index into [param ids]) after the motor batch ran,
## and tells each player its row. [param reads] ([FcRosterReads]) walks the players in gs-sim.
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, native: Object, reads: Object) -> void:
	var asked: PackedFloat64Array = reads.heads(tick, ids, players, rows)
	if not asked.is_empty():
		reads.give(native.post_head(asked, asked.size() / IN, FcVolumePrefilter.SLACK))


## Rows gs-sim answered since the library was loaded, and those whose slot had not run.
static func counters(native: Object) -> Vector2i:
	if native == null:
		return Vector2i.ZERO
	var c: PackedInt64Array = native.counters()
	return Vector2i(c[7], c[8]) if c.size() > 8 else Vector2i.ZERO
