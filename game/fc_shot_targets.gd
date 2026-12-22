extends RefCounted
## The targets a firing command names (FcNetCommand.view_targets), worked out in gs-sim: gs-net's `GSNetInterpolator.view_targets`
## (API 41). Script lists who is alive and where; the cone, each target's sample pair and its resume ease are the library's.

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayerNet := preload("fc_player_net.gd")

## [code]--cl_native_view_targets 0[/code], or [code]?cl_native_view_targets=0[/code] on a page: the bridge's script loop names them.
static var on: bool = FcFrameProbe.launch_value("cl_native_view_targets") != "0"


## The entries for [param behaviours]' living remote players in their order, or null where the script must do it: switched off, or an
## older gs-net or gs-sim. [param shot] is [code]GSNetInterpolator.view_targets[/code]'s.
static func ask(interpolator: Object, behaviours: Dictionary, eye: Vector3, aim: Vector3, shot: PackedFloat64Array) -> Variant:
	if not on or not interpolator.has_method(&"view_targets"):
		return null
	var ids := PackedInt64Array()
	var bodies := PackedVector3Array()
	var feet := PackedVector3Array()
	for id: int in behaviours:
		var other: FcPlayerNet = behaviours[id]
		if other.identity == null or other.identity.predicted or other.player == null or not other.player.is_alive():
			continue
		ids.append(other.identity.net_id)
		bodies.append(other.player.global_position)
		feet.append(other.net_position)
	return interpolator.call(&"view_targets", ids, bodies, feet, &"net_position", eye, aim, shot)  # perf-lint: allow dynamic_call one call a firing tick, by name for an older gs-net
