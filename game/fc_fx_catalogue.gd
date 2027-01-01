extends RefCounted
## Fatal Contact's effect catalogue, split from FcPresentation for length.

## gs-fx's decal pool (GSFxDecalPool, reset on reuse); below it a pooled decal would keep a stale size.
const DECAL_POOL_LEVEL := 15


static func make(fx_dir: String, explosion_id: StringName) -> GSFxCatalogue:
	var c := GSFxCatalogue.new()

	var muzzle := _scene(fx_dir, &"muzzle_flash", "muzzle_flash", 90, 1, 85, 90.0)
	muzzle.max_concurrent = 8
	c.add(_pooled(muzzle))
	# The expensive half of a firefight, and the first thing a low tier should not have.
	c.add(_pooled(_scene(fx_dir, &"impact_spark", "impact_spark", 500, 2, 45, 60.0, 1)))
	c.add(_pooled(_scene(fx_dir, &"stomp_puff", "impact_spark", 500, 2, 80, 80.0)))
	# Ten minutes; the ring is what bounds the count.
	var hole := _scene(fx_dir, &"bullet_hole", "bullet_hole", 600000, 1, 20, 50.0, 1)
	hole.kind = GSFxDef.Kind.DECAL
	# gs-fx 15's decal pool resets a reused hole to the scene's size before FcHoleSizes refits it, so a penetration
	# hole never keeps another weapon's size; the oldest moves in place once the ring is full (`cl_decal_pool 0`: off).
	if GSAddonApi.build_level("gs_fx") >= DECAL_POOL_LEVEL:
		hole.set(&"pooled", true)
	c.add(hole)
	c.add(_scene(fx_dir, &"death_burst", "death_burst", 1500, 12, 70, 80.0, 2))
	# Drawn at every quality and above all but the hurt flash: where something went off is information.
	c.add(_scene(fx_dir, explosion_id, "explosion", 1400, 10, 85, 140.0))

	# A launcher's rear blast: a short puff and sparks thrown backwards from the muzzle.
	c.add(_scene(fx_dir, &"backblast", "backblast", 700, 3, 60, 60.0))

	var hurt := GSFxDef.new()
	hurt.id = &"hurt_flash"
	hurt.kind = GSFxDef.Kind.SCREEN
	# Low, and still behind the player's off switch and the rate limit: a fast full-screen flash is a hazard.
	hurt.flash_peak = 0.28
	hurt.flash_colour = Color(0.85, 0.12, 0.12)
	hurt.flash_decay_ms = 260
	c.add(hurt)

	AwGrenadeFx.add_defs(c)

	var shake := GSFxDef.new()
	shake.id = &"hurt_shake"
	shake.kind = GSFxDef.Kind.SHAKE
	shake.shake_trauma = 0.35
	c.add(shake)

	var big_shake := GSFxDef.new()
	big_shake.id = &"death_shake"
	big_shake.kind = GSFxDef.Kind.SHAKE
	big_shake.shake_trauma = 0.7
	c.add(big_shake)

	return c


# hot-script: rules runs when a weapon, its art or its effects are built, picked or used. Per-tick work here: WRITE IT IN RUST.
static func _scene(fx_dir: String, id: StringName, scene: String, lifetime_ms: int, cost: int, priority: int, max_distance: float, min_quality: int = 0) -> GSFxDef:
	var d := GSFxDef.new()
	d.id = id
	d.scene_path = "%s/%s.tscn" % [fx_dir, scene]
	d.lifetime_ms = lifetime_ms
	d.cost = cost
	d.priority = priority
	d.max_distance = max_distance
	d.min_quality = min_quality
	return d


## [param d] reused from gs-fx's per-scene pool (level 13; `--fx-pool-per-scene 0` frees each as before).
## Not bullet_hole: FcHoleSizes refits only the shot's own hole, so it uses gs-fx's decal pool, which resets it ([method make]).
static func _pooled(d: GSFxDef) -> GSFxDef:
	if &"pooled" in d:
		d.set(&"pooled", true)
	return d
