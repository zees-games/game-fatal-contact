extends GSNetBehaviour

## A monster over the wire: where it is, which way it faces, how hurt it is, what it is doing.
##
## gs-npc's [GSNpcNetSync] fields, on this game's net behaviour — the split that addon
## exists to make, since gs-npc cannot name gs-net. Server-authoritative and never
## predicted: a monster's position comes out of a navigation graph and a brain, neither of
## which a client could reproduce, so the client interpolates and draws.
##
## [b]Monsters were not replicated at all before this.[/b] The horde ran on the server and a
## connected player was hurt by monsters they could not see; only an offline game or a
## listen server ever showed one.

## The server's row. Null on a client.
var npc: GSNpcInstance = null

## The body this moves: the server's monster, or a client's mirror of it.
var body: Node3D = null

var net_x: float = 0.0
var net_y: float = 0.0
var net_z: float = 0.0
var net_yaw: int = 0
var net_health: int = 0
var net_state: int = 0


func _register_net_vars() -> void:
	_mirrored_as(&"npc", "fc_npc_net.gd")

	for spec in GSNpcNetSync.specs():
		var field := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			field.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			field.interpolated()


## `GSSimBodyMirror`: reads every body into its behaviour before a snapshot and draws a client's from it. Null
## without a gs-sim that has it.
static var _mirror: Object = null


static func mirror() -> Object:
	if _mirror == null and ClassDB.class_exists(&"GSSimBodyMirror"):
		_mirror = ClassDB.instantiate(&"GSSimBodyMirror")

	return _mirror


## Names what gs-sim does for this script: where the body is and how it is drawn. A script that extends it keeps its own `pull` and `_draw`.
func _mirrored_as(shape: StringName, stock: String) -> void:
	var native := mirror()

	if native != null:
		native.call(&"bind", self, stock, shape)  # perf-lint: allow dynamic_call once per body


## Reads one body now, for its announcement; the bridge reads all of them every tick.
static func pull_now(behaviour: GSNetBehaviour) -> void:
	var native := mirror()

	if native != null:
		native.call(&"pull", behaviour)  # perf-lint: allow dynamic_call once per spawn


## Every body in [param nets] (values are behaviours), in one call.
static func pull_all(nets: Dictionary) -> void:
	var native := mirror()

	if native != null:
		native.call(&"pull_all", nets)  # perf-lint: allow dynamic_call one call a tick
