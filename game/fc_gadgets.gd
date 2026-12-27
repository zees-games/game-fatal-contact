extends RefCounted

## The game rules of the claymore, the guided launchers and the illumination round. Mines are tripped and missiles guided
## by gs-sim's `GSSimFlights` (the rows of [FcProjectiles]); this tells it which projectiles are which and who is locked
## on, and tells the clients. A gs-sim without it leaves mines inert and missiles straight.

const FcEvents := preload("fc_events.gd")
const FcKnifeEvents := preload("fc_knife_events.gd")
const FcProjectileRows := preload("fc_projectile_rows.gd")

const MINE := &"claymore"
## The round that leaves a flare.
const ILLUM := &"illum_round"
## Launchers that take a lock: radians a second they turn, and the height of a top attack (0 flies straight).
const SEEKERS := {&"javelin": [1.6, 40.0], &"stinger": [2.6, 0.0]}
## The lock HUD's class.
const CLASS := &"GSSimSeeker"
const ARM_SECONDS := 2.0
## Half of a 60 degree arc.
const COS_HALF := 0.866
const RANGE := 5.0
## Feet to the body's middle.
const LIFT := 0.9
## A lock the server holds lasts this long, and is taken only for a shot fired this close to its mark.
const LOCK_SECONDS := 10.0
const COS_LAUNCH := 0.9
const LOCK_RANGE := 500.0
const FLARE_HEIGHT := 18.0
const FLARE_END_HEIGHT := 3.0
const FLARE_SECONDS := 25.0

## Something every client has to hear: the body of a MORE event, led by its [enum FcKnifeEvents.More]. The authority only.
signal said(body: PackedByteArray)

var game: Node = null

## gs-sim's rows, null with a library that has none.
var _native: Object = null


func attach(p_game: Node, projectiles: RefCounted) -> void:
	game = p_game
	if not FcProjectileRows.available():
		return
	var rows := FcProjectileRows.new()
	projectiles.set(&"_rows", rows)
	_native = rows.native
	# An analytic map's script world holds no vehicles: the flights ask physics for them (gs-sim API 198).
	if _native.has_method(&"set_bodies"):
		_native.call(&"set_bodies", game)
	_native.call(&"mine_kind", MINE, ARM_SECONDS, COS_HALF, RANGE, LIFT)
	for kind: StringName in SEEKERS:
		var flight: Array = SEEKERS[kind]
		_native.call(&"seeker_kind", kind, float(flight[0]), float(flight[1]), COS_LAUNCH, LOCK_RANGE, LOCK_SECONDS)
	var _laid: int = projectiles.connect(&"launched", _on_launched)
	var _gone: int = projectiles.connect(&"detonated", _on_detonated)


## A mine laid: the rows are given the player table that trips it. The authority only.
func _on_launched(spawn: GSWeaponSpawn) -> void:
	if spawn.id == MINE and game.is_authority:
		_native.call(&"set_trip_state", game.state_table())


## A mine or an illumination round gone off: the clients end their copy of the mine, or light the flare too.
func _on_detonated(at: Vector3, spawn: GSWeaponSpawn) -> void:
	if not game.is_authority or (spawn.id != MINE and spawn.id != ILLUM):
		return
	var mine := spawn.id == MINE
	var writer := GSNetWriter.new()
	writer.write_varint(FcKnifeEvents.More.MINE_BLOWN if mine else FcKnifeEvents.More.FLARE)
	writer.write_varint(maxi(0, spawn.owner_entity) if mine else 0)
	writer.write_vector3_range(at, -FcEvents.LAUNCH_EXTENT, FcEvents.LAUNCH_EXTENT, 24)
	said.emit(writer.to_bytes())
	if not mine:
		_native.call(&"flare", game, at, FLARE_HEIGHT, FLARE_END_HEIGHT, FLARE_SECONDS)


func _hold(owner: int, instance: int) -> void:
	if _native == null:
		return
	var vehicle: Object = game.vehicles.find(instance) if instance > 0 and game.vehicles != null else null
	_native.call(&"hold", owner, vehicle.node if vehicle != null else null)


## A client's [constant FcEvents.Ask.LOCK]: the vehicle its launcher holds, 0 for none. Told on to the clients, whose
## copy of the missile is guided as the server's is.
func asked(owner: int, reader: GSNetReader) -> void:
	var instance := maxi(0, reader.read_varint())
	if owner <= 0:
		return
	_hold(owner, instance)
	var writer := GSNetWriter.new()
	writer.write_varint(FcKnifeEvents.More.HOMING)
	writer.write_varint(owner)
	writer.write_varint(instance)
	said.emit(writer.to_bytes())


## The client's side of [signal said], the sub-kind already read.
func receive(kind: int, reader: GSNetReader, projectiles: RefCounted) -> void:
	var owner := reader.read_varint()
	if kind == FcKnifeEvents.More.HOMING:
		_hold(owner, reader.read_varint())
	elif kind == FcKnifeEvents.More.FLARE and _native != null:
		var at := reader.read_vector3_range(-FcEvents.LAUNCH_EXTENT, FcEvents.LAUNCH_EXTENT, 24)
		_native.call(&"flare", game, at, FLARE_HEIGHT, FLARE_END_HEIGHT, FLARE_SECONDS)
	elif kind == FcKnifeEvents.More.MINE_BLOWN:
		projectiles.blow(MINE, owner, reader.read_vector3_range(-FcEvents.LAUNCH_EXTENT, FcEvents.LAUNCH_EXTENT, 24))
