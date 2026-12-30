extends RefCounted
## The map's PVS before a bot's sight ray (cvar `fc_bot_pvs`), as the Source engine asks it before its own trace (`CCSBot::IsVisible`): a cluster pair that no position can see between needs no ray. The PVS is the one gs-net already holds for snapshot interest (`GSNetVisibility`, attached by the module on a converted map with vis data). Same answers: the set only says "no" where the map's world brushes block every line between the two clusters (doors count as open); `fc_bot_pvs_verify` (scale128 `--pvsverify`) casts the ray anyway and counts every disagreement.
## Only the settings and the counters are here: gs-sim's `GSSimFcSight` asks the set (`GSSimPvs`), the bots' world holds one.

## The game's meta holding the map's set, written by the module when it attaches the set to its netcode.
const META := &"fc_bot_pvs_set"

## Cvar `fc_bot_pvs`: 0 casts every sight ray.
static var enabled := true
## Cvar `fc_bot_pvs_verify`: every pair the set rules out is also cast, and every ask is also put to the script set;
## [method stats] counts what disagreed. The ray's answer is the one used.
static var verify := false
## Counting switch for the bench and the suite ([method stats]); off, nothing is counted.
static var counting := false
static var _sight: Object = GSNativeHooks.make(&"GSSimFcSight", "the bots' PVS is not counted")


## Asks, pairs ruled out, ruled-out pairs whose ray was clear, native answers that differed from the script's.
# native-twin: GSSimFcSight.pvs_stats
static func stats() -> PackedInt64Array:
	return _sight.pvs_stats()


# native-twin: GSSimFcSight.reset_pvs_stats
static func reset_stats() -> void:
	_sight.reset_pvs_stats()
