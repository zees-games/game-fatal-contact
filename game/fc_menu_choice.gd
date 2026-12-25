extends RefCounted
## What the start menu chose for a solo match that the config binder does not take: the tick rate and plain cvars.

const FcGame := preload("fc_game.gd")
const FcSimHost := preload("fc_sim_host.gd")
const CHANNEL := "arena.sim_server"
## GameSpice Menu's choice applier, by path: a server build may have none.
const APPLIER := "res://addons/gs_menu/launch/gs_native_choice.gd"


# hot-script: read once when the match starts, never per tick
static func chosen() -> Dictionary:
	if not ResourceLoader.exists(FcSimHost.START_OPTIONS):
		return {}
	return load(FcSimHost.START_OPTIONS).values()


# hot-script: checks the menu's value once when the match starts, never per tick
## The menu's `sv_tickrate`, or 0 when it chose none or one the game cannot run.
static func rate_from(values: Dictionary) -> int:
	var rate := int(str(values.get("sv_tickrate", "0")).to_float())
	if rate == 0:
		return 0
	if rate < FcGame.MIN_TICK_RATE or rate > FcGame.MAX_TICK_RATE:
		GSLog.warn(CHANNEL, "start menu asked for %d Hz, outside %d-%d" % [rate, FcGame.MIN_TICK_RATE, FcGame.MAX_TICK_RATE])
		return 0
	print("SIM_HOST tick rate %d (start menu)" % rate)  # check-logging: allow print (the SIM_HOST lines are the bench output perf_bench and soak read)
	return rate


# hot-script: called once when the match starts, never per tick
## A rate chosen on the menu wins over the tiers, and re-tiering never climbs past it.
static func tick_rate(retier: Object, tiered: int) -> int:
	var rate := rate_from(chosen())
	retier.cap = rate
	return rate if rate > 0 else tiered


## The values that are not config fields (the binder has applied those) go on the console.
static func apply(server: GSServer, config: Object) -> void:
	var values := chosen()
	var rest := {}
	for key: String in values:
		if key == "sv_tickrate" or key == "bot_quota" or (key.begins_with("fc_") and key.trim_prefix("fc_") in config):
			continue
		rest[key] = values[key]
	if not rest.is_empty() and ResourceLoader.exists(APPLIER):
		load(APPLIER).apply(server.console, rest)
