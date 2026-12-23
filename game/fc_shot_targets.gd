extends RefCounted
## The targets a firing command names (FcNetCommand.view_targets), worked out in gs-sim over a roster it keeps: who is
## there is read again after a join or a leave, who is alive is written by each GSHealth as it changes, so a shot walks
## no players here. Older libraries: script lists the living for `view_targets` (gs-net API 41), or the bridge does it all.

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcPlayerNet := preload("fc_player_net.gd")

const ROSTER_CLASS := &"GSSimViewRoster"

## [code]--cl_native_view_targets 0[/code], or [code]?cl_native_view_targets=0[/code] on a page: the bridge's script loop names them.
static var on: bool = FcFrameProbe.launch_value("cl_native_view_targets") != "0"
## [code]cl_native_view_roster 0[/code], the same two ways: script lists the living players of each shot.
static var roster_on: bool = FcFrameProbe.launch_value("cl_native_view_roster") != "0"

var _roster: Object = ClassDB.instantiate(ROSTER_CLASS) if ClassDB.class_exists(ROSTER_CLASS) else null
## The registry whose joins and leaves are heard; a reconnect makes another.
var _registry: Object = null
var _stale := true
var _known := -1
## Health node -> what its `alive_changed` was connected to. Untyped on purpose: someone who left is a freed key, and
## looping a typed dictionary past one corrupts memory in a release build.
var _heard: Dictionary = {}


## The entries for [param behaviours]' living remote players in their order, or null where the script must do it: switched off, or an
## older gs-net or gs-sim. [param shot] is [code]GSNetInterpolator.view_targets[/code]'s.
func ask(net: GSNetManager, behaviours: Dictionary, eye: Vector3, aim: Vector3, shot: PackedFloat64Array) -> Variant:
	var interpolator: Object = net.interpolator
	if not on or not interpolator.has_method(&"view_targets"):
		return null
	if roster_on and _roster != null and interpolator.has_method(&"view_roster_targets") and _filed(net.registry, behaviours):
		var named: Variant = interpolator.call(&"view_roster_targets", _roster, &"net_position", eye, aim, shot)  # perf-lint: allow dynamic_call one call a firing tick, by name for an older gs-net
		if named != null:
			return named
	return _ask_listed(interpolator, behaviours, eye, aim, shot)


func _ask_listed(interpolator: Object, behaviours: Dictionary, eye: Vector3, aim: Vector3, shot: PackedFloat64Array) -> Variant:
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


## Whether the roster holds everyone in [param behaviours]; it is filled again here after a join or a leave.
func _filed(registry: GSNetRegistry, behaviours: Dictionary) -> bool:
	if registry != _registry:
		_registry = registry
		_stale = true
		var _c := registry.registered.connect(_on_roster_changed.unbind(1))
		_c = registry.unregistered.connect(_on_roster_changed.unbind(2))
	if _stale or behaviours.size() != _known:
		_stale = not _fill(behaviours)
		_known = behaviours.size()
	return not _stale


func _on_roster_changed() -> void:
	_stale = true


## False when someone cannot be filed yet, or an older gs-combat does not say who died: the next shot tries again.
func _fill(behaviours: Dictionary) -> bool:
	for health: Variant in _heard:
		if is_instance_valid(health):
			(health as GSHealth).disconnect(&"alive_changed", _heard[health])
	_heard.clear()
	_roster.call(&"clear")
	for id: int in behaviours:
		var other: FcPlayerNet = behaviours[id]
		if other.identity == null or other.player == null:
			return false
		if other.identity.predicted:
			continue
		var health: GSHealth = other.player.health
		if not health.has_signal(&"alive_changed"):
			return false
		var net_id: int = other.identity.net_id
		_roster.call(&"put", net_id, other.player, other, health.alive)
		_heard[health] = Callable(_roster, &"set_living").bind(net_id)
		var _c := health.connect(&"alive_changed", _heard[health])
	return true
