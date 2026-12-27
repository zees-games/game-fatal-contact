extends "fc_net_host.gd"
## The thrown-knife events between server and clients, carried as the KNIFE sub-kind of MORE.

const FcKnifeEvents := preload("fc_knife_events.gd")
const FcRespawnWire := preload("fc_respawn_wire.gd")
const FcWeaponPacks := preload("fc_weapon_packs.gd")
const FcPaths := preload("fc_paths.gd")
const FcNetProps := preload("fc_net_props.gd")
const NET_VEHICLES := "res://game/fc_net_vehicles.gd"

const NET_AIR := "res://game/fc_net_air.gd"

## Client side: the server runs weapons this machine does not have; [param why] is for the player.
signal weapons_refused(why: String)

## Made by the first [method air_net].
var _air_net: RefCounted = null
## Made the first time `fc_vehicles` is on.
var _vehicle_net: RefCounted = null
## The map's physics props on the wire.
var _props_net := FcNetProps.new(self)

## The knives layer this bridge last connected to.
var _watched_knives: Node = null
## Whether the respawn delay's signal is connected: once for the game, not per map.
var _watching_respawn_waits := false


## Follows the knives layer; server side, every tick, because a map change builds a new one.
func _watch_knives() -> void:
	if net == null or not net.is_server or game == null:
		return
	if game.vehicles_on or _vehicle_net != null:
		_vehicles().watch()
	var layer: Node = game.knives
	if layer == _watched_knives:
		return
	_watched_knives = layer
	if not _watching_respawn_waits:
		_watching_respawn_waits = true
		game.respawn_wait_started.connect(func(victim: int, sec: float) -> void:
			_send_event(0, FcEvents.Kind.MORE, FcRespawnWire.write_wait(victim, sec)))
	if layer != null:
		layer.changed.connect(_on_knife_changed)


## Tells a joiner of every knife flying, lying or stuck now.
func _send_knives_signon(peer_id: int) -> void:
	if _vehicle_net != null:
		_vehicle_net.signon(peer_id)
	if game == null or game.knives == null:
		return
	for k in game.knives.entries():
		var motion: Vector3 = k.velocity if k.phase == 0 else k.facing
		_send_event(peer_id, FcEvents.Kind.MORE, _knife_body(k.id, k.owner, k.phase, k.victim, k.at, motion))


func _vehicles() -> RefCounted:
	if _vehicle_net == null:
		_vehicle_net = (load(FcPaths.rebase(NET_VEHICLES)) as GDScript).new()
		_vehicle_net.bridge = self
	return _vehicle_net


## The weather on the wire. The server's module hooks it once the bridge has its game, and tells each player who is ready.
func air_net() -> RefCounted:
	if _air_net == null:
		_air_net = (load(FcPaths.rebase(NET_AIR)) as GDScript).new()
		_air_net.bridge = self
	return _air_net


## A client's `use` or seat-change press.
func _on_vehicle_ask(player: Object, reader: GSNetReader) -> void:
	if player != null and game.vehicles != null:
		game.vehicles.ask(player.player_id, reader.read_uint(8))


## One knife event with the boomerang curve (glide and turn) the layer holds for it.
func _knife_body(id: int, owner: int, phase: int, victim: int, at: Vector3, motion: Vector3) -> PackedByteArray:
	var layer: Node = game.knives
	if GSAddonApi.build_level("gs_weapon") < FcKnifeEvents.GLIDE_LEVEL:
		return FcKnifeEvents.write_knife(id, owner, phase, victim, at, motion)
	return FcKnifeEvents.write_knife(id, owner, phase, victim, at, motion, layer.glides(id), layer.turn_of(id))


func _on_knife_changed(id: int, owner: int, phase: int, victim: int, at: Vector3, motion: Vector3) -> void:
	_send_event(0, FcEvents.Kind.MORE, _knife_body(id, owner, phase, victim, at, motion))


## Client side: one MORE event; a sub-kind this build does not know is skipped.
func _apply_more_event(reader: GSNetReader) -> void:
	var more := FcKnifeEvents.read_more(reader)
	match more:
		FcKnifeEvents.More.KNIFE:
			var k := FcKnifeEvents.read_knife(reader)
			if bool(k["ok"]) and game != null and game.knives != null:
				if GSAddonApi.build_level("gs_weapon") >= FcKnifeEvents.GLIDE_LEVEL:
					game.knives.call(
						&"mirror", int(k["id"]), int(k["owner"]), int(k["phase"]), int(k["victim"]), k["at"], k["motion"],
						bool(k.get("glide", false)), k.get("turn", Vector3.ZERO)
					)
				else:
					game.knives.mirror(int(k["id"]), int(k["owner"]), int(k["phase"]), int(k["victim"]), k["at"], k["motion"])
		FcKnifeEvents.More.VEHICLES:
			if net != null and not net.is_server and game != null:
				_vehicles().apply(reader)
		FcKnifeEvents.More.MAP_PROPS:
			if net != null and not net.is_server and game != null:
				_props_net.apply(reader)
		FcKnifeEvents.More.WEATHER:
			if net != null and not net.is_server and game != null:
				air_net().apply_weather(reader)
		FcKnifeEvents.More.DISASTER:
			if net != null and not net.is_server and game != null:
				air_net().apply_disaster(reader)
		FcKnifeEvents.More.HOMING, FcKnifeEvents.More.MINE_BLOWN, FcKnifeEvents.More.FLARE:
			if game != null and game.projectiles != null:
				game.projectiles.gadgets.receive(more, reader, game.projectiles)
		FcKnifeEvents.More.HOST:
			_apply_host_reply(reader)
		FcKnifeEvents.More.WEAPON_PACKS:
			if net != null and not net.is_server:
				_follow_weapon_packs(FcWeaponPacks.read(reader))
		FcKnifeEvents.More.RESPAWN_WAIT:
			var wait := FcRespawnWire.read_wait(reader)
			if bool(wait["ok"]) and game != null:
				game.respawn_delay.note(int(wait["victim"]), float(wait["sec"]))


## Client side: the physics props that moved.
func receive_props(payload: PackedByteArray) -> void:
	if net != null and not net.is_server and game != null:
		_props_net.moved(payload)


## Client side: this machine's weapon list made the server's, or [signal weapons_refused] when it cannot be.
func _follow_weapon_packs(told: Dictionary) -> void:
	if not bool(told["ok"]):
		return
	var why: String = FcContent.Roles.follow(told["packs"], int(told["sum"]))
	if why != "":
		GSLog.error("arena.roles", "the server's weapons are not here", {"why": why, "packs": ", ".join(told["packs"] as PackedStringArray)})
		weapons_refused.emit(why)
