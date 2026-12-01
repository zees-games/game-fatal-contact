extends GSSpawnDirector
## gs-spawn's director with Fatal Contact's batched sight. The scatter pick (`GSSpawnScoring.pick_scatter`) is gs-spawn's and asks
## `can_see` enemy by enemy; here the first question about a site first asks [member seen_any_fn] for all of them, which on a flat
## trace is one native call and fills the stack's per-tick memo, so the pair-by-pair answers that follow are lookups.

## `(at: Vector3, enemies: Array) -> bool`: whether any enemy sees a site, all of them asked at once (and remembered).
var seen_any_fn: Callable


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

	return super(pool, context, rng)
