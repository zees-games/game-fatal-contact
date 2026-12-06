extends RefCounted

## The stages of a map change on the solo sim host, one `SIM_HOST_STAGE <unix ms> <label> (+<ms since the last> ms)` line
## each in the server's log, so `tools/sim_host_rotation.gd` lays them on the client's own marks by the wall clock.
## About fifteen lines a change; off in every other process (the sim server turns it on).

const PREFIX := "SIM_HOST_STAGE "

static var enabled := false
static var _last_usec := 0


static func mark(label: String) -> void:
	if not enabled:
		return
	var now := Time.get_ticks_usec()
	var gap := (now - _last_usec) / 1000 if _last_usec > 0 else 0
	_last_usec = now
	print("%s%d %s (+%d ms)" % [PREFIX, int(Time.get_unix_time_from_system() * 1000.0), label, gap])  # check-logging: allow print (bench output sim_host_rotation reads)
