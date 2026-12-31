extends "../game/fc_net_bridge.gd"

## headless_websnap's bridge: records what [code]FcNetLink[/code] hands it, in order, and decodes nothing. A snapshot is logged as [code]"snap <tick>:<part>"[/code] (the 32-bit tick every snapshot
## starts with, then the byte the suite put after it), an event as [code]"event"[/code], a map message as [code]"map"[/code].

var seen: Array[String] = []


@warning_ignore("native_method_override")
func receive_snapshot(payload: PackedByteArray) -> GSResult:
	var reader := GSNetReader.new(payload)
	var tick := reader.read_uint(32)
	var part := reader.read_uint(8)
	seen.append("snap %d:%d" % [tick, part])
	return GSResult.success(payload.size())


@warning_ignore("native_method_override")
func receive_event(payload: PackedByteArray) -> GSResult:
	seen.append("event")
	return GSResult.success(payload.size())


@warning_ignore("native_method_override")
func receive_map(payload: Dictionary) -> GSResult:
	seen.append("map")
	return GSResult.success(payload.size())
