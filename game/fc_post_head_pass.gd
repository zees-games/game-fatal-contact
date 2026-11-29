extends RefCounted
## The players' post-head pass in one gs-sim call (cvar sv_native_post_head, docs/native-server-tick.md): after the
## batched loop's motor run, gs-sim's [code]GSSimServerTick.post_head[/code] answers for every motor row at once what
## [code]FcPlayerBody.tick_post_head[/code] otherwise works out per player before its weapons: whether the tick may skip
## the map's volumes (the prefilter's mark, the body's reaches and the feet within the slack of the tick start), the
## hitbox height scale and the end feet. A player whose row says skip, and whose state still stands on those feet,
## takes [code]FcPlayerBody._post_head_fast[/code]; every other one the script path. Same states to the bit:
## headless_post_head_parity (the body's head_verify runs both and counts the rows that disagree).

const FcNativePhases := preload("fc_native_phases.gd")
const FcPlayerBody := preload("fc_player_body.gd")
const FcVolumePrefilter := preload("fc_volume_prefilter.gd")

## cvar sv_native_post_head: 1 answers the batched rows through gs-sim, 0 leaves every player on the script path.
static var enabled := true
## The parity counters and the verify switch are the body's ([code]FcPlayerBody.head_verify[/code], head_fast,
## head_checked, head_misses): it reads them on its own path, and the body does not preload this pass.
## Floats per row in and out (gs_sim_players::post_head IN and OUT).
const IN := 3
const OUT := 6

var _rows := PackedFloat64Array()
var _answered: Array[FcPlayerBody] = []
var _missing := false


## Whether [param native] (the native tick's [code]GSSimServerTick[/code], which owns the motor slots) can answer.
func ready_on(native: Object) -> bool:
	if not enabled or native == null:
		return false
	if _missing:
		return false
	if not native.has_method(&"post_head"):
		_missing = true
		GSLog.warn(FcNativePhases.CHANNEL, "sv_native_post_head: gs-sim lacks GSSimServerTick.post_head; the post-head stays in script")
		return false
	return true


## Answers this tick's motor rows ([param rows] >= 0, by roster index into [param ids]) after the motor batch ran,
## and tells each player its row.
func run(tick: int, ids: Array[int], players: Dictionary, rows: PackedInt32Array, native: Object) -> void:
	var n := ids.size()
	if _rows.size() < n * IN:
		_rows.resize(n * IN)
	var count := 0
	_answered.clear()
	for i in range(n):
		if rows[i] < 0:
			continue
		var player: FcPlayerBody = players[ids[i]]
		var gate := player.head_gate(tick)
		if gate < 0.0:
			continue
		var b := count * IN
		_rows[b] = player.controller.motor.batch_slot
		_rows[b + 1] = gate
		_rows[b + 2] = player._head_ratio
		player._head_tick = tick
		player._head_row = count
		_answered.append(player)
		count += 1
	if count == 0:
		return
	var out: PackedFloat64Array = native.post_head(_rows, count, FcVolumePrefilter.SLACK)
	for player in _answered:
		player._head_out = out


## Rows gs-sim answered since the library was loaded, and those whose slot had not run.
static func counters(native: Object) -> Vector2i:
	if native == null:
		return Vector2i.ZERO
	var c: PackedInt64Array = native.counters()
	return Vector2i(c[7], c[8]) if c.size() > 8 else Vector2i.ZERO
