extends RefCounted
## The pellet tracer's cache proof (fc_native_shots.gd `_cache_current`) in one GameSpice Sim call over every hitbox set.
## A set, box or manager with its own script methods is proved by the script loop, as is a library without the class.

const HITBOX_SET_HOOKS: PackedStringArray = ["hitboxes", "entity_owner"]
const HITBOX_HOOKS: PackedStringArray = ["resolve_owner"]
const MANAGER_HOOKS: PackedStringArray = ["_entity_id_of"]

## What [method current] answers.
const STALE := 0
const CURRENT := 1
const ASK := -1

var _native: Object = null
var _manager: GSCombatManager = null


func _init(manager: GSCombatManager) -> void:
	if not GSSim.has(&"shot_proof") or GSNativeHooks.overridden(manager, GSCombatManager, MANAGER_HOOKS, "shot proof"):
		return
	_manager = manager
	_native = ClassDB.instantiate(&"GSSimShotProof")
	_native.setup(is_plain)


## Whether hitbox set or box [param node] keeps the methods gs-sim answers for.
static func is_plain(node: Object) -> bool:
	if node is GSHitboxSet:
		return not GSNativeHooks.overridden(node, GSHitboxSet, HITBOX_SET_HOOKS, "shot proof")
	return node is GSHitbox and not GSNativeHooks.overridden(node, GSHitbox, HITBOX_HOOKS, "shot proof")


## Whether the rows of [param kept] still name [param sets], their boxes and entities; [constant ASK] when the script must look.
## native-twin: GSSimShotProof.current
func current(sets: Array[GSHitboxSet], kept: Array[GSHitboxSet], base: PackedInt32Array, entities: PackedInt64Array,
		owners: PackedInt64Array) -> int:
	if _native == null:
		return ASK
	return _native.current(sets, kept, base, entities, owners, _manager._owner_ids)
