extends Node3D

## What comes out of a body on a critical kill: points, and maybe a health pack.
##
## [b]Server-authoritative and drawn everywhere.[/b] On the authority this holds real
## [GSPickup]s in a [GSPickupField], ticked with the game and swept against every live
## player's simulated position; a client holds only drawn copies, created by DROP and
## removed by TAKEN, because a client that took its own pickups would be one that decides
## what it has. The same class on both ends so the two cannot disagree about what a drop is.
##
## [b]The points are the genre's reward for a critical[/b]: they burst out of the body and
## whoever walks through them collects them. They count per player ([member points]); a
## server owner sets how many, what one is worth, whether a health pack comes too, whether
## any kill drops them, and how long they lie there (all `fc_drop_*` cvars). See
## game-fatal-contact's docs/modes.md.

const FcContent := preload("fc_content.gd")
const FcHitchCvars := preload("fc_hitch_cvars.gd")
const FcPlayer := preload("fc_player.gd")
const FcRosterReads := preload("fc_roster_reads.gd")

enum Kind { POINT, HEALTH, AMMO }

## A world pack's wire id is this plus its spot's index, so it can never meet a kill drop's
## (those count up from 1) and a joiner is told the same id the others already hold.
const PACK_ID_BASE := 1000000

## A drop is out: [param id] is its number on the wire, [param from] where the body was
## (the points burst from there), [param at] where it lands. Server side.
signal dropped(id: int, kind: int, at: Vector3, from: Vector3, value: int)

## A player walked through points worth [param value]. Authority only; FcProgress files them as the pickup source.
signal points_collected(taker: int, value: int)

## A drop is gone: [param taker] took it, or 0 when it expired. Server side.
signal taken(id: int, taker: int)

## How many points a lethal critical drops. 0 drops none.
var points_per_kill: int = 5

## What one point adds to its taker's count.
var point_value: int = 1

## Health a health pack gives; 0 drops no pack.
var health_amount: float = 25.0

## Whether the map's own health and ammo packs are out. See [method set_packs].
var packs_enabled: bool = true

## Health in a world health pack, and the share (0 to 1) of every weapon's reserve cap an ammo
## pack refills, and the seconds either takes to come back.
var pack_health: float = 50.0
var pack_ammo_share: float = 0.5
var pack_respawn_sec: float = 20.0

## Whether every kill drops, rather than only a critical one.
var any_kill: bool = false

## Seconds a drop lies there before it goes.
var life_sec: float = 10.0

## Whether this end decides who takes what. False on a client.
var is_authority: bool = true

## Whether this end draws drops. False on a headless server.
var draws: bool = false

## player id -> points collected this match.
var points: Dictionary = {}

var field: GSPickupField = null
## cvar sv_pickup_native: whether the field's respawn waits and reach test run in gs-sim.
static var pickup_native := true
var _field_native := true
var _tick_rate: int = FcContent.TICK_RATE
var _next_id: int = 1

## id -> {"pickup": GSPickup, "kind": int, "value": int, "expires": int}. Authority side.
var _live: Dictionary = {}
## Each live drop's "expires", pushed on every write ([method resync_expiry]); null runs the script walk.
var _deadlines: Object = ClassDB.instantiate(&"GSSimDeadlines") if ClassDB.class_exists(&"GSSimDeadlines") else null

## One per map pack spot: {"pickup": GSPickup, "kind": int, "id": int, "at": Vector3}. Kept for
## the life of the layer, unlike a kill's drop: the family's [GSPickup] does the respawn.
## Authority side.
var _packs: Array[Dictionary] = []

## id -> {"node": Node3D, "value": int, "kind": int, "from": Vector3, "at": Vector3, "age": float,
## "taker_at": Variant}. Drawing side.
var _drawn: Dictionary = {}
## gs-sim's motion rows for [member _drawn]: it ages and moves the models. Null without the library (or with one
## older than the class), and then [method _process] runs the loop itself.
var _rows: Object = ClassDB.instantiate(&"GSSimDropRows") if ClassDB.class_exists(&"GSSimDropRows") else null
## The players dictionary of the tick in progress (id -> entry, as [method tick] takes it), read by [method _wants].
var _tick_players := {}
## `sv_native_roster_reads`: where the takers stand, read in gs-sim.
var _reads := FcRosterReads.new()
## This tick's takers and where they are, side by side (reused).
var _ids: PackedInt32Array = PackedInt32Array()
var _at: PackedVector3Array = PackedVector3Array()
## Drop ids that expired this tick, reused so a tick allocates nothing for them.
var _expired: Array[int] = []

## id -> {"kind", "value"} for every drop this end has been told about, drawn or not: the
## point count a HUD shows is kept from it, and a headless client draws nothing.
var _known: Dictionary = {}

## Where a player is, for a point flying to its taker. Set by the game: id -> Vector3 or null.
var position_of: Callable = Callable()

## Drawn models parked hidden for the next drop (cl_drop_pool), one list per [enum Kind]. A kill drew six new
## meshes and six new materials on every client; a pooled one is shown again and shares one template's.
var _spare_points: Array[Node3D] = []
var _spare_health: Array[Node3D] = []
var _spare_ammo: Array[Node3D] = []
## kind -> the Node3D a pooled model is duplicated from (resources shared, never drawn itself).
var _templates: Dictionary[int, Node3D] = {}
## Every [enum Kind] a pool keeps, for the load cover.
const POOLED_KINDS: Array[int] = [Kind.POINT, Kind.HEALTH, Kind.AMMO]
## Models parked per kind under the load cover: one kill's points and its health pack, twice over.
const SPARES_WARM := 12
## Models kept parked per kind at most; a model given back past this is freed.
const SPARES_KEEP := 48


static func bind_cvars(add_cvar: Callable) -> void:
	add_cvar.call("sv_pickup_native", "1" if pickup_native else "0", "Map packs and drops: gs-sim answers which respawns are due and which pickups are in reach; 0 asks each one in script, to the same takes.",
		GSConVar.FLAG_ARCHIVE).with_min(0.0).with_max(1.0).changed.connect(_set_pickup_native)


static func _set_pickup_native(_old: String, new_value: String) -> void:
	pickup_native = new_value.to_float() >= 0.5


func setup(tick_rate: int) -> void:
	_tick_rate = maxi(tick_rate, 1)
	field = GSPickupField.new()
	field.name = "Field"
	field.tick_rate = _tick_rate
	field.is_authority = is_authority
	# Packs and drops never move and every add or remove calls refresh(), so the reach table is kept.
	field.set(&"static_pickups", true)
	add_child(field)


## Puts the map's packs out: [param spots] is {"kind": Kind, "at": Vector3} each. Replaces any
## already out, so a rule change or a map change is one call. Authority side.
func set_packs(spots: Array, tick: int) -> void:
	for pack in _packs:
		var old: GSPickup = pack["pickup"]
		if is_instance_valid(old):
			field.remove_child(old)
			old.queue_free()
		if pack["announced"]:
			taken.emit(int(pack["id"]), 0)
			mirror_taken(int(pack["id"]), 0)
	_packs.clear()
	field.refresh()

	if not is_authority or not packs_enabled:
		return

	for index in range(spots.size()):
		var spot: Dictionary = spots[index]
		var kind := int(spot["kind"])
		var pickup := GSPickup.new()
		pickup.name = "Pack%d" % index
		pickup.item_id = &"ammo_pack" if kind == Kind.AMMO else &"health"
		pickup.count = int(pack_health) if kind == Kind.HEALTH else 0
		pickup.respawn_sec = maxf(pack_respawn_sec, 0.5)
		pickup.radius = 1.2
		pickup.height = 2.0
		pickup.set_tick_rate(_tick_rate)
		pickup.set_meta(&"pack", index)
		field.add_child(pickup)
		pickup.global_position = spot["at"]
		var entry := {
			"pickup": pickup, "kind": kind, "id": PACK_ID_BASE + index,
			"at": spot["at"], "announced": false,
		}
		_packs.append(entry)
		pickup.respawned.connect(_announce_pack.bind(index))
		_announce_pack(tick, index)
	field.refresh()


## What a joiner is told: every pack that is out right now. A pack that is taken is told as it
## comes back. Authority side.
func packs_out() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for pack in _packs:
		if (pack["pickup"] as GSPickup).available:
			out.append({
				"id": pack["id"], "kind": pack["kind"], "at": pack["at"],
				"value": int(pack_health) if int(pack["kind"]) == Kind.HEALTH else 0,
			})
	return out


func pack_count() -> int:
	return _packs.size()


func packs_available() -> int:
	return packs_out().size()


func _announce_pack(_tick: int, index: int) -> void:
	var pack := _packs[index]
	pack["announced"] = true
	var at: Vector3 = pack["at"]
	var value := int(pack_health) if int(pack["kind"]) == Kind.HEALTH else 0
	dropped.emit(int(pack["id"]), int(pack["kind"]), at, at, value)
	mirror_drop(int(pack["id"]), int(pack["kind"]), at, at, value)


## A kill happened. Drops what the rules say at [param where]. Authority side; returns how
## many drops went out.
func on_kill(where: Vector3, critical: bool, tick: int, p_seed: int) -> int:
	if not is_authority or (not critical and not any_kill):
		return 0

	var made := 0
	var rng := RandomNumberGenerator.new()
	# Seeded from the death so a replay of the same kill scatters the same way.
	rng.seed = p_seed

	for i in range(maxi(points_per_kill, 0)):
		var angle := TAU * (float(i) + rng.randf() * 0.5) / float(maxi(points_per_kill, 1))
		var reach := rng.randf_range(1.0, 2.2)
		_spawn(Kind.POINT, point_value, where, where + Vector3(cos(angle) * reach, 0.0, sin(angle) * reach), tick)
		made += 1

	if health_amount > 0.0:
		_spawn(Kind.HEALTH, int(health_amount), where, where + Vector3(0.0, 0.0, 0.0), tick)
		made += 1

	return made


func _spawn(kind: int, value: int, from: Vector3, at: Vector3, tick: int) -> void:
	var id := _next_id
	_next_id += 1

	var pickup := GSPickup.new()
	pickup.name = "Drop%d" % id
	pickup.item_id = &"point" if kind == Kind.POINT else &"health"
	pickup.count = value
	pickup.respawn_sec = 0.0
	pickup.radius = 1.0
	pickup.height = 2.0
	pickup.set_tick_rate(_tick_rate)
	pickup.set_meta(&"drop_id", id)
	field.add_child(pickup)
	pickup.global_position = Vector3(at.x, from.y, at.z)

	_live[id] = {
		"pickup": pickup, "kind": kind, "value": value,
		"expires": tick + int(life_sec * float(_tick_rate)),
	}
	if _deadlines != null:
		_deadlines.set_due(id, int(_live[id]["expires"]))
	field.refresh()
	dropped.emit(id, kind, pickup.global_position, from, value)
	# An authority that also draws (offline, a listen server) draws its own; a client is
	# told by DROP.
	mirror_drop(id, kind, pickup.global_position, from, value)


## Whether [method tick] has anything to do: with no live drop and no pack it returns before reading its players,
## so the game need not build them.
func has_work() -> bool:
	return is_authority and field != null and not (_live.is_empty() and _packs.is_empty())


## The living players of [param state] (GSSimPlayerState) that may have a pickup in reach, in id order as the game's own
## walk; null when the field or the library cannot say, and the game hands over everybody.
func takers_in(state: Object, tick: int) -> Variant:
	if not pickup_native or not field.has_method(&"names_takers") or not field.call(&"names_takers"):  # perf-lint: allow dynamic_call one per tick, the pinned gs-loadout may lack it
		return null
	var named: PackedInt64Array = field.call(&"takers_in", state, tick)  # perf-lint: allow dynamic_call same
	named.sort()
	return named


## One tick: every live player sweeps the drops, and old ones go. Authority side.
## [param players] is id -> the [FcPlayer], or {"position": Vector3, "hurt": bool, "heal": Callable}. A player
## in reach of a pickup is replaced by such an entry.
func tick(tick: int, players: Dictionary) -> void:
	if not is_authority or field == null or (_live.is_empty() and _packs.is_empty()):
		return

	if _field_native != pickup_native:
		_field_native = pickup_native
		# By name: a pinned gs-loadout may be older than either.
		field.set(&"tick_native", pickup_native)  # perf-lint: allow dynamic_call only when the cvar changes
		field.set(&"sweep_native", pickup_native)  # perf-lint: allow dynamic_call same

	# Respawns first, so a pack that comes back this tick can be taken this tick.
	var _back := field.tick(tick)

	# One bound method for the field's whole life (not a new lambda every tick); it reads this tick's players.
	_tick_players = players
	if not field.wants_fn.is_valid():
		field.wants_fn = _wants

	var reads := _reads.ready()
	if reads != null:
		_ids = reads.standing(players)
		_at = reads.standing_at()
	else:
		_ids.clear()
		_at.clear()
		for id: int in players:
			var who: Variant = players[id]
			_ids.append(id)
			_at.append((who as Dictionary)["position"] if who is Dictionary else (who as FcPlayer).controller.state.position)

	for i in _near(tick):
		var id := _ids[i]
		if not players[id] is Dictionary:
			players[id] = {"position": _at[i], "player": players[id]}  # perf-lint: allow alloc only a player not yet given as an entry, once per tick it is looked at
		var entry: Dictionary = players[id]
		var swept := field.sweep(id, _at[i], tick)
		if swept.is_empty():
			continue
		entry = _filled(entry)
		for pickup in swept:
			if pickup.has_meta(&"pack"):
				var pack := _packs[int(pickup.get_meta(&"pack"))]
				var give := &"ammo" if pickup.item_id == &"ammo_pack" else &"heal"
				if give == &"ammo" and entry.has("ammo"):
					(entry["ammo"] as Callable).call(pack_ammo_share)
				elif give == &"heal" and entry.has("heal"):
					(entry["heal"] as Callable).call(float(pickup.count))
				taken.emit(int(pack["id"]), id)
				mirror_taken(int(pack["id"]), id)
				continue
			var drop_id := int(pickup.get_meta(&"drop_id", 0))
			if pickup.item_id == &"point":
				points[id] = int(points.get(id, 0)) + pickup.count
				points_collected.emit(id, pickup.count)
			elif entry.has("heal"):
				(entry["heal"] as Callable).call(float(pickup.count))
			_forget(drop_id, id)

	# Collected first (_forget erases from _live); no keys() copy on the ticks nothing expires.
	if _deadlines != null:
		for drop_id: int in _deadlines.due(tick):
			_expired.append(drop_id)
	else:
		for drop_id: Variant in _live:
			if tick >= int(_live[drop_id]["expires"]):
				_expired.append(int(drop_id))
	if not _expired.is_empty():
		for drop_id: int in _expired:
			_forget(drop_id, 0)
		_expired.clear()


## Pushes every live drop's "expires" again, for a caller that rewrote them (a tick-rate change).
func resync_expiry() -> void:
	if _deadlines == null:
		return
	for drop_id: int in _live:
		_deadlines.set_due(drop_id, int(_live[drop_id]["expires"]))


## Indices into [member _at] of the takers to sweep: the field's native prefilter where it has one, else all.
func _near(tick: int) -> PackedInt32Array:
	if field.has_method(&"reachers"):  # perf-lint: allow dynamic_call one per tick, the pinned gs-loadout may lack it
		return field.call(&"reachers", _at, tick)  # perf-lint: allow dynamic_call same
	return PackedInt32Array(range(_at.size()))  # perf-lint: allow alloc older gs-loadout only


## The field's wants_fn: whether [param taker] (in this tick's players) wants [param pickup].
func _wants(taker: int, pickup: GSPickup) -> bool:
	if pickup.item_id == &"health" or pickup.item_id == &"ammo_pack":
		var entry: Variant = _tick_players.get(taker)
		if entry == null:
			return false
		var filled := _filled(entry)
		var key := "hurt" if pickup.item_id == &"health" else "needs_ammo"
		return filled.has(key) and bool(filled[key])
	return true


## A sweeper given as {"position", "player"} (the game's, each tick) gets what it lacks and how to give it
## the first time a pickup asks; one given whole (a suite's) is left as it is.
static func _filled(entry: Dictionary) -> Dictionary:
	if entry.has("hurt") or not entry.has("player"):
		return entry
	var p: Object = entry["player"]
	entry["hurt"] = p.health.health < p.health.max_health
	entry["heal"] = func(amount: float) -> void: var _h: Variant = p.health.heal(amount)
	entry["needs_ammo"] = p.needs_ammo()
	entry["ammo"] = func(share: float) -> void: p.refill_ammo(share)
	return entry


func _forget(id: int, taker: int) -> void:
	var entry: Dictionary = _live.get(id, {})

	if entry.is_empty():
		return

	_live.erase(id)
	if _deadlines != null:
		_deadlines.clear(id)
	var pickup: GSPickup = entry["pickup"]
	if is_instance_valid(pickup):
		# Out of the field NOW, not at the end of the frame: a server runs several ticks
		# in one frame, and a pickup still in the field's list after queue_free is swept
		# again as a freed object (four errors in headless_match before this).
		field.remove_child(pickup)
		pickup.queue_free()
	field.refresh()
	taken.emit(id, taker)
	mirror_taken(id, taker)


# --- Drawing ----------------------------------------------------------------

## A drop the server announced, drawn here. Client side (and a listen server's).
func mirror_drop(id: int, kind: int, at: Vector3, from: Vector3, value: int) -> void:
	_known[id] = {"kind": kind, "value": value}

	if not draws or _drawn.has(id):
		return

	var node := _take_model(kind)
	# A map's pack is bigger than a kill's drop: it is something to walk to across a room.
	if id >= PACK_ID_BASE:
		node.scale = Vector3.ONE * 2.2
	if node.get_parent() == null:
		add_child(node)
	node.global_position = from + Vector3(0.0, 1.0, 0.0)
	set_process(true)
	_drawn[id] = {"node": node, "kind": kind, "value": value, "from": from, "at": at, "age": 0.0, "taker": 0}
	if _rows != null:
		_rows.add(id, node, from, at)


## A drop the server says is gone: flown to its taker and counted, or simply gone.
func mirror_taken(id: int, taker: int) -> void:
	var known: Dictionary = _known.get(id, {})
	_known.erase(id)

	# The authority counted it when it was taken; a client counts what TAKEN tells it.
	if not is_authority and taker != 0 and int(known.get("kind", -1)) == Kind.POINT:
		points[taker] = int(points.get(taker, 0)) + int(known.get("value", 0))

	var entry: Dictionary = _drawn.get(id, {})

	if entry.is_empty():
		return

	if taker == 0:
		_give_back(entry["node"] as Node3D, int(entry["kind"]))
		_drawn.erase(id)
		if _rows != null:
			_rows.remove(id)
		return

	entry["taker"] = taker
	entry["age"] = 0.0
	if _rows != null:
		_rows.take(id, taker)


## Burst, settle, spin; and a taken point flies to its taker. Frame rate, drawing only.
func _ready() -> void:
	set_process(false)


func _process(delta: float) -> void:
	if _drawn.is_empty():
		set_process(false)
		return
	if _rows != null:
		_process_rows(delta)
		return
	for id in _drawn.keys():
		var entry: Dictionary = _drawn[id]
		var node: Node3D = entry["node"]
		entry["age"] = float(entry["age"]) + delta
		var age: float = entry["age"]

		if int(entry["taker"]) != 0:
			var target: Variant = position_of.call(int(entry["taker"])) if position_of.is_valid() else null
			if target == null or age > 0.3:
				_give_back(node, int(entry["kind"]))
				_drawn.erase(id)
				continue
			node.global_position = node.global_position.lerp((target as Vector3) + Vector3(0.0, 1.0, 0.0), clampf(age / 0.3, 0.0, 1.0))
			continue

		# Out of the body in an arc over the first 0.4 s, then bobbing where it landed.
		var burst := clampf(age / 0.4, 0.0, 1.0)
		var from: Vector3 = entry["from"]
		var at: Vector3 = entry["at"]
		var ground := from.lerp(at, burst)
		var arc := 1.0 + 1.6 * sin(burst * PI) * (1.0 - burst * 0.5)
		node.global_position = ground + Vector3(0.0, (arc if burst < 1.0 else 0.45 + 0.08 * sin(age * 4.0)), 0.0)
		node.rotation.y = age * 4.0


## [method _process] with the rows in gs-sim: only a taken drop comes back here, for where its taker is.
func _process_rows(delta: float) -> void:
	var taken_rows: PackedInt64Array = _rows.step(delta)
	for i in range(0, taken_rows.size(), 2):
		var id := int(taken_rows[i])
		var taker := int(taken_rows[i + 1])
		var target: Variant = position_of.call(taker) if position_of.is_valid() else null  # perf-lint: allow dynamic_call only a taken drop, for 0.3 s
		if target != null and _rows.fly(id, target):
			continue
		var entry: Dictionary = _drawn.get(id, {})  # perf-lint: allow all only a finished flight
		if not entry.is_empty():
			_give_back(entry["node"] as Node3D, int(entry["kind"]))
		_drawn.erase(id)
		_rows.remove(id)


## A model for a drop of [param kind]: a parked one shown again (already a child), or with cl_drop_pool 0 a new one.
func _take_model(kind: int) -> Node3D:
	if not FcHitchCvars.drop_pool:
		return _model(kind)
	var list := _spares_of(kind)
	while not list.is_empty():
		var node: Node3D = list.pop_back()
		if is_instance_valid(node):
			node.scale = Vector3.ONE
			node.rotation = Vector3.ZERO
			node.visible = true
			return node
	return _pooled_model(kind)


## The parked models of [param kind] (the list itself, so a caller appends to it).
func _spares_of(kind: int) -> Array[Node3D]:
	match kind:
		Kind.HEALTH:
			return _spare_health
		Kind.AMMO:
			return _spare_ammo
	return _spare_points


## A new model sharing [param kind]'s template meshes and materials.
func _pooled_model(kind: int) -> Node3D:
	var template: Node3D = _templates.get(kind, null)
	if template == null:
		template = _model(kind)
		_templates[kind] = template
	return template.duplicate() as Node3D  # perf-lint: allow alloc only on a pool miss


## [param node] is done with: parked hidden for the next drop, or freed (cl_drop_pool 0, or the pool full).
func _give_back(node: Node3D, kind: int) -> void:
	if not is_instance_valid(node):
		return
	var list := _spares_of(kind)
	if not FcHitchCvars.drop_pool or list.size() >= SPARES_KEEP or node.get_parent() != self:
		node.queue_free()
		return
	node.visible = false
	list.append(node)


## Parks [constant SPARES_WARM] models of each kind and appends their materials to [param into], for the load
## cover to draw once. Nothing on an end that does not draw, or with cl_drop_pool 0.
func warm_spares(into: Array) -> void:  # perf-lint: allow untyped_array the load cover's list holds any warmable kind
	if not draws or not FcHitchCvars.drop_pool:
		return
	for kind: int in POOLED_KINDS:
		var list := _spares_of(kind)
		while list.size() < SPARES_WARM:
			var node := _pooled_model(kind)
			node.visible = false
			add_child(node)
			list.append(node)
		GSRenderWarmup.collect(list[0] as Node, into)


## One fresh model of each kind, for the load cover to draw for real (cl_drop_warm); the caller owns and frees them.
func warm_samples() -> Array[Node3D]:
	var out: Array[Node3D] = []
	if draws:
		for kind: int in POOLED_KINDS:
			out.append(_pooled_model(kind))
	return out


## Parked models of [param kind] (tests).
func spare_count(kind: int) -> int:
	return _spares_of(kind).size()


func _exit_tree() -> void:
	for kind: int in _templates:
		var template: Node3D = _templates[kind]
		if is_instance_valid(template):
			template.free()
	_templates.clear()


## A point is a gold disc on its edge; a health pack a green cross. Drawn, no art.
static func _model(kind: int) -> Node3D:
	var root := Node3D.new()
	var mesh := MeshInstance3D.new()
	var material := StandardMaterial3D.new()

	if kind == Kind.AMMO:
		# A squat orange crate with a lighter band: the rounds. Bigger than a point, so a pack
		# reads across a room.
		var crate := BoxMesh.new()
		crate.size = Vector3(0.5, 0.3, 0.32)
		mesh.mesh = crate
		material.albedo_color = Color(0.95, 0.55, 0.1)
		material.emission_enabled = true
		material.emission = Color(0.45, 0.2, 0.02)
		var band := MeshInstance3D.new()
		var strap := BoxMesh.new()
		strap.size = Vector3(0.12, 0.34, 0.36)
		band.mesh = strap
		var band_material := StandardMaterial3D.new()
		band_material.albedo_color = Color(0.95, 0.92, 0.8)
		band.material_override = band_material
		root.add_child(band)
	elif kind == Kind.POINT:
		var disc := CylinderMesh.new()
		disc.top_radius = 0.18
		disc.bottom_radius = 0.18
		disc.height = 0.05
		mesh.mesh = disc
		mesh.rotation.x = PI * 0.5
		material.albedo_color = Color(1.0, 0.8, 0.15)
		material.metallic = 0.8
		material.roughness = 0.3
		material.emission_enabled = true
		material.emission = Color(0.6, 0.45, 0.05)
	else:
		var bar := BoxMesh.new()
		bar.size = Vector3(0.45, 0.15, 0.15)
		mesh.mesh = bar
		var cross := MeshInstance3D.new()
		var upright := BoxMesh.new()
		upright.size = Vector3(0.15, 0.45, 0.15)
		cross.mesh = upright
		cross.material_override = material
		root.add_child(cross)
		material.albedo_color = Color(0.2, 0.9, 0.35)
		material.emission_enabled = true
		material.emission = Color(0.05, 0.4, 0.1)

	mesh.material_override = material
	root.add_child(mesh)
	return root


## How many drops this end has been told about and not told gone, drawn or not.
func known_count() -> int:
	return _known.size()


func live_count() -> int:
	return _live.size()


func drawn_count() -> int:
	return _drawn.size()


func describe() -> Dictionary:
	return {
		"live": _live.size(), "drawn": _drawn.size(), "points": points,
		"points_per_kill": points_per_kill, "health": health_amount, "any_kill": any_kill,
	}
