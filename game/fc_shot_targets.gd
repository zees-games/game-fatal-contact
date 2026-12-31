extends GSSimFcShotTargets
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
