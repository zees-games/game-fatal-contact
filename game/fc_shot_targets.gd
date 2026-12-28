extends RefCounted
## The targets a firing command names (FcNetCommand.view_targets), worked out in gs-sim over a roster it keeps: who is
## there is read again after a join or a leave, who is alive is written by each GSHealth as it changes, so a shot walks
## no players here.

const FcSideLoops := preload("fc_side_loops.gd")
const FcPlayerNet := preload("fc_player_net.gd")

const ROSTER_CLASS := &"GSSimViewRoster"

var _roster: Object = FcSideLoops.make_native(ROSTER_CLASS, &"set_living")
## The registry whose joins and leaves are heard; a reconnect makes another.
var _registry: Object = null
var _stale := true
var _known := -1
## Health node -> what its `alive_changed` was connected to. Untyped on purpose: someone who left is a freed key, and
## looping a typed dictionary past one corrupts memory in a release build.
var _heard: Dictionary = {}


## The entries for [param behaviours]' living remote players in their order; none without gs-sim's interpolator.
## [param shot] is [code]GSNetInterpolator.view_roster_targets[/code]'s.
func ask(net: GSNetManager, behaviours: Dictionary, eye: Vector3, aim: Vector3, shot: PackedFloat64Array) -> Array:  # perf-lint: allow untyped_array the wire entries, once a shot
	if _roster == null:
		return []
	_file(net.registry, behaviours)
	var named: Variant = net.interpolator.view_roster_targets(_roster, &"net_position", eye, aim, shot)
	return named if named is Array else []


## The roster itself, with everyone in [param behaviours] filed.
func roster(registry: GSNetRegistry, behaviours: Dictionary) -> Object:
	if _roster != null:
		_file(registry, behaviours)
	return _roster


## Files everyone in [param behaviours] again after a join or a leave.
func _file(registry: GSNetRegistry, behaviours: Dictionary) -> void:
	if registry != _registry:
		_registry = registry
		_stale = true
		var _c := registry.registered.connect(_on_roster_changed.unbind(1))
		_c = registry.unregistered.connect(_on_roster_changed.unbind(2))
	if _stale or behaviours.size() != _known:
		_stale = not _fill(behaviours)
		_known = behaviours.size()


func _on_roster_changed() -> void:
	_stale = true


## False when someone has no body yet: the others are filed, and the next shot tries again.
func _fill(behaviours: Dictionary) -> bool:
	for health: Variant in _heard:
		if is_instance_valid(health):
			(health as GSHealth).disconnect(&"alive_changed", _heard[health])
	_heard.clear()
	_roster.clear()
	var all := true
	for id: int in behaviours:
		var other: FcPlayerNet = behaviours[id]
		if other.identity == null or other.player == null:
			all = false
			continue
		if other.identity.predicted:
			continue
		var health: GSHealth = other.player.health
		var net_id: int = other.identity.net_id
		_roster.put(net_id, other.player, other, health.alive)
		_heard[health] = Callable(_roster, &"set_living").bind(net_id)
		var _c := health.connect(&"alive_changed", _heard[health])
	return all
