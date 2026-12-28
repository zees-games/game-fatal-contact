extends RefCounted
## The bots at the bomb targets of a Day of Defeat map, from gs-sim ([code]GSSimMapBombs[/code]): once a second it holds the
## use key for each bot at a target its side can plant or defuse. Without it bots leave the targets alone. A person's key
## comes in through press_for and release_for of [code]fc_map_io.gd[/code].

const FcNativePhases := preload("fc_native_phases.gd")
const CLASS := &"GSSimMapBombs"
## How near its target a bot goes to stand, metres.
const STAND := 1.0
const EVERY_SEC := 1.0

## Null on a map without bomb targets.
var _native: Object = null


func _init(io: GSMapIO) -> void:
	for e: GSMapEntity in io.entities:
		if not (e is GSMapBombTarget):
			continue
		if _native == null:
			_native = ClassDB.instantiate(CLASS) if ClassDB.class_exists(CLASS) else null
			if _native == null:
				FcNativePhases.warn_off("bots at bomb targets", CLASS)
				return
		var target := e as GSMapBombTarget
		_native.add_target(target, target.index, target.origin(io), target.wins(io), target.bombing_team())


## One tick of the host, with the bodies the map's logic was stepped with. [param node] is the map's [code]fc_map_io.gd[/code].
# hot-script: rules one call a tick, on the few maps with bomb targets
func step(node, bodies: Array) -> void:
	if _native != null:
		var io: GSMapIO = node.world.io
		_native.step(node.use, bodies, node.game._players, node.game.BOT_SESSION_BASE, node.use.reach, io.now, roundi(io.rate * EVERY_SEC))


## Where the target is whose blast wins the point that is map entity [param point]; null when no working one does.
# hot-script: rules once per objective refresh
func goal(point: int) -> Variant:
	return _native.goal(point) if _native != null else null
