## The `sv_retier*` cvars (the solo server's live tick-rate change and its cost ladder, fc_tick_retier.gd). Split out of
## fc_module_cvars.gd for the size gate.
extends RefCounted

const FcTickRetier := preload("fc_tick_retier.gd")


## `sv_tickrate` set on the running server takes effect at once, not at gs-server's "next map change" (FC never reaches that one):
## the server applies it and [method FcTickRetier.apply] moves the game, the netcode and every client, the round carrying on.
static func bind_tickrate(module, tickrate: GSConVar) -> void:
	var _err := tickrate.changed.connect(_on_tickrate.bind(module), CONNECT_DEFERRED)


## Deferred, so gs-server's own handler has queued the value first. [param module] is untyped: the cvar outlives an unloaded module.
static func _on_tickrate(_old: String, value: String, module) -> void:
	if not is_instance_valid(module) or module.server == null or module.game == null or value.to_int() == module.game.tick_rate:
		return
	var server: GSServer = module.server
	var _pended: bool = server.apply_pending_tickrate()
	if not FcTickRetier.new().apply(module.game, module, server.tickrate()):
		return
	if server.state == GSServer.State.HIBERNATING:
		Engine.physics_ticks_per_second = maxi(1, server.config.hibernate_tickrate)
	# A rate set by hand stays: the solo server's auto re-tier would move it again.
	var retier: GSConVar = module.console.find_cvar("sv_retier")
	if retier != null and FcTickRetier.enabled:
		var _off := retier.set_value("0")
		module.log_info("sv_tickrate set by hand: sv_retier is now 0 (1 lets the rate follow load again)", {"rate": server.tickrate()})


## Registers them on [param module] (an [FcModule], which owns add_cvar).
static func register(module) -> void:
	module.add_cvar("sv_retier", "1" if FcTickRetier.enabled else "0",
		"Solo server: 1 (default) = the tick rate follows solo_tick_tiers as bots and players come and go and under sustained overload; 0 = the rate chosen at boot stays",
		GSConVar.FLAG_ARCHIVE).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.enabled = new_value.to_int() != 0)
	module.add_cvar("sv_retier_min_sec", str(FcTickRetier.min_sec),
		"Least seconds between two tick-rate changes (a bot count on a tier's edge must not rebuild the map every time); 0 = no wait",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.min_sec = maxf(new_value.to_float(), 0.0))
	module.add_cvar("sv_retier_over_sec", str(FcTickRetier.over_sec),
		"Seconds ticks must cost more than their length before the tick rate steps one tier down; 0 = never for load",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.over_sec = maxf(new_value.to_float(), 0.0))
	module.add_cvar("sv_retier_ladder", FcTickRetier.ladder,
		"Solo server: the tick rates it may run, highest first (default 66,44,33,22): it runs the highest whose tick cost (sv_retier_quantile, the median) fits with sv_retier_headroom to spare, stepping down under load and back up when a higher one fits; empty = only solo_tick_tiers and the step down",
		GSConVar.FLAG_ARCHIVE).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.ladder = new_value.strip_edges())
	module.add_cvar("sv_retier_headroom", str(FcTickRetier.headroom),
		"Share of a tick's length its tick cost (sv_retier_quantile) may use on a ladder rung (0.85 = 15% spare)",
		GSConVar.FLAG_ARCHIVE).with_min(0.1).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.headroom = clampf(new_value.to_float(), 0.1, 1.0))
	module.add_cvar("sv_retier_quantile", str(FcTickRetier.quantile),
		"Which share of recent tick costs the ladder judges: 0.5 = the median, 0.95 = the slow tail",
		GSConVar.FLAG_ARCHIVE).with_min(0.5).with_max(0.99).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.quantile = clampf(new_value.to_float(), 0.5, 0.99))
	module.add_cvar("sv_retier_up_sec", str(FcTickRetier.up_sec),
		"Seconds a higher ladder rung must fit before the tick rate steps up to it; 0 = never steps up",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.up_sec = maxf(new_value.to_float(), 0.0))
	module.add_cvar("sv_retier_retry_sec", str(FcTickRetier.retry_sec),
		"Seconds after a step down for load before a higher rung is tried again, doubling with each further step down at the same player count; 0 = no hold",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			FcTickRetier.retry_sec = maxf(new_value.to_float(), 0.0))
