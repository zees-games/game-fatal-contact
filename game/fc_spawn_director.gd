extends GSSpawnDirector
## gs-spawn's director with Fatal Contact's batched sight. The scatter pick (`GSSpawnScoring.pick_scatter`) is gs-spawn's and asks
## `can_see` enemy by enemy; here the first question about a site first asks [member seen_any_fn] for all of them, which on a flat
## trace is one native call and fills the stack's per-tick memo, so the pair-by-pair answers that follow are lookups.

## `(at: Vector3, enemies: Array) -> bool`: whether any enemy sees a site, all of them asked at once (and remembered).
var seen_any_fn: Callable
## GSSpawnScoring's `scatter_draw`: every draw of a pick and its sight questions in one native call, empty to draw in script.
var draw_clear_fn: Callable
## The `can_see_fn` [member seen_any_fn] answers for. A replaced `can_see_fn` is asked enemy by enemy.
var paired_fn: Callable


func _init(seen_any: Callable = Callable(), paired: Callable = Callable(), draw_clear: Callable = Callable()) -> void:
	seen_any_fn = seen_any
	paired_fn = paired
	draw_clear_fn = draw_clear


## gs-spawn asks `site_seen` once a site where it knows the key.
func _context(request: GSSpawnRequest) -> Dictionary:
	var context := super(request)
	if seen_any_fn.is_valid() and paired_fn.is_valid() and can_see_fn == paired_fn:
		context["site_seen"] = seen_any_fn
		context["scatter_draw"] = draw_clear_fn
	return context


func _pick_by_strategy(pool: Array[GSSpawnSite], context: Dictionary, rng: RandomNumberGenerator) -> GSSpawnSite:
	var base: Variant = context.get("can_see", null)

	if seen_any_fn.is_valid() and base is Callable and (base as Callable).is_valid():
		var enemies: Array = context.get("enemies", [])
		var primed := [Vector3.INF]
		var plain: Callable = base
		var batch := seen_any_fn
		context["can_see"] = func(from: Vector3, to: Vector3) -> bool:
			if primed[0] != to:
				primed[0] = to
				batch.call(to, enemies)

			return bool(plain.call(from, to))

	return super(pool if rules.strategy.contains("scatter") else _rested(pool), context, rng)


## The sites not used by the last few picks, or all of them when every one was. `scatter` keeps its own memory; the other modes take the one best site every time, so without this a death spot or the furthest corner comes up again and again.
func _rested(pool: Array[GSSpawnSite]) -> Array[GSSpawnSite]:
	var fresh: Array[GSSpawnSite] = []

	for site in pool:
		if not _recent.has(site.position):
			fresh.append(site)

	return fresh if not fresh.is_empty() else pool
