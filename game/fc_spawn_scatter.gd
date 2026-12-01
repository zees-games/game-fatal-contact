extends RefCounted
## The scatter tunables onto a `GSSpawnRules`: the server's (`spawn_settings`), then the mode's own `spawn_scatter` on top.

const FcMode := preload("fc_mode.gd")
## The defaults, under `FcPlayerStack.spawn_settings` (`GSSpawnRules.scatter_*`; 0 turns a limit off): `scatter_enemy_radius` metres within which an enemy damps a site, `scatter_seen_factor` the chance a pick ignores sight, `scatter_min_gap` the no-two-on-one-point gap, `scatter_rest_sec` how long a used site rests, `scatter_draws` the most sight tests (0 until every site is spent), `scatter_protection_relief` how far spawn protection relaxes sight. A mode may override any of them (`FcMode.spawn_scatter`).
const DEFAULTS := {
	"scatter_enemy_radius": 15.0, "scatter_seen_factor": 0.05, "scatter_min_gap": 2.0,
	"scatter_rest_sec": 8.0, "scatter_draws": 0, "scatter_protection_relief": 0.0,
}
const CHANNEL := "fc_spawn_scatter"


## An unknown key in a mode's dictionary is an error, not ignored.
static func apply(r: GSSpawnRules, settings: Dictionary, mode: FcMode) -> void:
	var merged := {}  # perf-lint: allow alloc once per map change

	for key in settings:
		if str(key).begins_with("scatter_"):  # perf-lint: allow string_build once per map change
			merged[key] = settings[key]

	if mode != null:
		for key in mode.spawn_scatter:
			if not merged.has(key):
				GSLog.error(CHANNEL, "unknown spawn_scatter key in the mode, ignored", {"key": key, "mode": mode.id})  # perf-lint: allow alloc
				continue

			merged[key] = mode.spawn_scatter[key]

	r.scatter_enemy_radius = maxf(float(merged["scatter_enemy_radius"]), 0.0)
	r.scatter_seen_factor = clampf(float(merged["scatter_seen_factor"]), 0.0, 1.0)
	r.scatter_min_gap = maxf(float(merged["scatter_min_gap"]), 0.0)
	r.scatter_rest_sec = maxf(float(merged["scatter_rest_sec"]), 0.0)
	r.scatter_draws = maxi(int(merged["scatter_draws"]), 0)
	r.scatter_protection_relief = clampf(float(merged["scatter_protection_relief"]), 0.0, 1.0)
