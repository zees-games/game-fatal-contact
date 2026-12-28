extends RefCounted
## The targets a firing command names (FcNetCommand.view_targets), worked out in gs-sim over a roster it keeps: who is
## there is read again after a join or a leave, who is alive is written by each GSHealth as it changes, so a shot walks
## no players here.

const FcSideLoops := preload("fc_side_loops.gd")
const FcPlayerNet := preload("fc_player_net.gd")

const ROSTER_CLASS := &"GSSimViewRoster"

static var _side_bits: Object = ClassDB.instantiate(&"GSSimFcSideBits")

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


static var _port_targets: Object = ClassDB.instantiate(&"GSSimFcLate") if ClassDB.class_exists(&"GSSimFcLate") else null

## The roster itself, with everyone in [param behaviours] filed.
# native-twin: GSSimFcLate.roster
func roster(registry: GSNetRegistry, behaviours: Dictionary) -> Object:
	return _port_targets.roster(self, registry, behaviours)


## Files everyone in [param behaviours] again after a join or a leave.
# native-twin: GSSimFcSideBits.file_roster
func _file(registry: GSNetRegistry, behaviours: Dictionary) -> void:
	_side_bits.file_roster(self, registry, behaviours)


func _on_roster_changed() -> void:
	_stale = true

