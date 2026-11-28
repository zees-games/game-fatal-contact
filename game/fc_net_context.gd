extends RefCounted

## What a profile or a bench says about where the simulation ran: sim host or not, threads, the server's
## last per-second line, and this client's clock and prediction (round trip, input lead and late reports,
## snaps, server pace, reconciles and replayed ticks). Read at a recording's start and end.

const FcSimHost := preload("fc_sim_host.gd")

const SERVER_LINE := "SIM_HOST "
## The hosted server's per-window tick spread (p50, p95, max, ticks over budget): the latency probe. A client that
## felt 300 ms shows here whether the server's tick spiked (max) or the time went elsewhere (link, client).
const SERVER_TICK_LINE := "SIM_HOST_TICK ms"


## [param bridge] is the client's net bridge (its `net` is the GSNetManager), or anything else when there is none.
static func describe(bridge: Object) -> Dictionary:
	var host: Variant = FcSimHost.live
	var hosted := host is Object and is_instance_valid(host) and bool((host as Object).get(&"up"))
	var out := {"sim_host": hosted, "threads": OS.get_processor_count()}
	if hosted:
		var line := last_server_line()
		if line != "":
			out["server"] = line
		var tick_line := last_server_line(SERVER_TICK_LINE)
		if tick_line != "":
			out["server_tick"] = tick_line
	var net: Variant = bridge.get(&"net") if bridge != null else null
	if not net is Object or bool((net as Object).get(&"is_server")):
		return out
	var clock: Variant = (net as Object).get(&"clock")
	if clock is Object:
		var c: Dictionary = (clock as Object).call(&"describe")
		out["rtt_ms"] = c.get("rtt_ms", 0)
		out["lead_ticks"] = int(c.get("tick", 0)) - int(c.get("server_tick", 0))
		out["target_lead"] = c.get("lead", 0)
		for key: String in ["snaps", "catch_ups", "floors", "lead_reports", "late_reports", "server_pace"]:
			if c.has(key):
				out[key] = c[key]
	if (net as Object).has_method(&"perf_counters"):
		var p: Dictionary = (net as Object).call(&"perf_counters")
		out["reconciles"] = p.get(&"reconciles", 0)
		out["skipped"] = p.get(&"skipped", 0)
		out["replayed_ticks"] = p.get(&"replayed_ticks", 0)
	var predictor: Variant = (net as Object).get(&"predictor")
	if predictor is Object:
		var d: Dictionary = (predictor as Object).call(&"describe")
		for key: String in ["mismatches", "no_prediction", "ticks_jumped", "ticks_repredicted", "replay_gaps", "replays", "unpredicted"]:
			if d.has(key):
				out[key] = d[key]
	return out


## The newest line starting with [param prefix] the hosted server wrote to its log ("" without one).
static func last_server_line(prefix: String = SERVER_LINE) -> String:
	var text := FileAccess.get_file_as_string(FcSimHost.server_log)
	var cut := text.rfind("\n" + prefix)
	if cut < 0:
		return ""
	var end := text.find("\n", cut + 1)
	return text.substr(cut + 1, (end if end > 0 else text.length()) - cut - 1).strip_edges()
