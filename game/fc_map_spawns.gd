extends RefCounted
## Which of a converted map's spawns each side uses now. The map's own spawn entities say so (gs-map [GSMapSpawnStages]): a spawn
## at a control point, or of a later stage, waits until its side is there. Host only; runs per round start, capture and map event.

const CHANNEL := "arena.map_spawns"
## Metres between a spawn of the map manifest and the entity it came from; the converter settles them on the floor and out of doors.
const REACH := 7.3
## Metres a spawn entity of the other side counts as farther off, since both sides may have spawns on one spot.
const OTHER_SIDE := 2.0
const TAGS: Dictionary[int, StringName] = {2: &"red", 3: &"blue"}

static var _side_bits: Object = ClassDB.instantiate(&"GSSimFcSideBits")

var game = null
## Null on a map without team spawn entities.
var stages: GSMapSpawnStages = null

var _io: GSMapIO = null
## Spawn index of the map to its entity, only the spawns that have one.
var _entities: Dictionary[int, GSMapTeamSpawn] = {}
## Point entity to the team that took it this round.
var _owners: Dictionary[int, int] = {}
var _busy := false


func _init(p_game, io: GSMapIO) -> void:
	game = p_game
	_io = io
	var made := GSMapSpawnStages.new(io)
	if made.spawns().is_empty():
		return
	stages = made
	for i in game.map.spawns.size():
		var from := _nearest(game.map.spawns[i].origin, game.map.spawn_tag(i))
		if from != null:
			_entities[i] = from


## A round starts: every point is back with its first owner.
func open() -> void:
	_owners.clear()
	if stages == null:
		return
	_busy = true
	stages.open(_io, _owners)
	_busy = false
	apply()


func captured(entity: int, team: int) -> void:
	if stages == null or entity < 0 or team == 0:
		return
	_owners[entity] = team
	_busy = true
	stages.captured(_io, _owners)
	_busy = false
	apply()


## The map switched a spawn itself.
# hot-script: rules runs when the map switches a spawn, never per tick
func heard() -> void:
	if not _busy:
		apply()


## Writes the sides onto the arena's spawn points and spawn sites. A state that leaves a side nowhere to come back is not taken.
# native-twin: GSSimFcSideBits.apply_spawns
func apply() -> void:
	var short: Variant = _side_bits.apply_spawns(self)
	if short != null:
		GSLog.debug(CHANNEL, "a side would have no spawn, kept the last ones", {"map": String(game.map.id), "left": short})


func _nearest(at: Vector3, tag: StringName) -> GSMapTeamSpawn:
	var best: GSMapTeamSpawn = null
	var best_d := REACH
	for s: GSMapTeamSpawn in stages.spawns():
		var d := s.origin(_io).distance_to(at)
		if tag != &"" and TAGS.get(s.team, &"") != tag:
			d += OTHER_SIDE
		if d < best_d:
			best_d = d
			best = s
	return best
