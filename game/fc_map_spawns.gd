extends RefCounted
## Which of a converted map's spawns each side uses now. The map's own spawn entities say so (gs-map [GSMapSpawnStages]): a spawn
## at a control point, or of a later stage, waits until its side is there. Host only; runs per round start, capture and map event.

const CHANNEL := "arena.map_spawns"
## Metres between a spawn of the map manifest and the entity it came from; the converter settles them on the floor and out of doors.
const REACH := 7.3
## Metres a spawn entity of the other side counts as farther off, since both sides may have spawns on one spot.
const OTHER_SIDE := 2.0
const TAGS: Dictionary[int, StringName] = {2: &"red", 3: &"blue"}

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
func heard() -> void:
	if not _busy:
		apply()


## Writes the sides onto the arena's spawn points and spawn sites. A state that leaves a side nowhere to come back is not taken.
func apply() -> void:
	var points: Array = game._spawn_points
	if stages == null or _entities.is_empty() or points.size() != game.map.spawns.size() or game.mode == null or not game.mode.is_team_mode():
		return
	var left := {&"red": 0, &"blue": 0}
	for i in points.size():
		var tag: StringName = side_at(i)
		if left.has(tag):
			left[tag] += 1
	if left[&"red"] == 0 or left[&"blue"] == 0:
		GSLog.debug(CHANNEL, "a side would have no spawn, kept the last ones", {"map": String(game.map.id), "left": left})
		return
	var sites := {}
	var stack = game.player_stack
	if stack != null and stack.spawns != null:
		for site: GSSpawnSite in stack.spawns.sites():
			sites[site.id] = site
	for i: int in _entities:
		var point: GSSpawnPoint = points[i]
		var tag := side_at(i)
		point.enabled = tag != &""
		if point.enabled:
			point.tags.assign([tag])
		var site: GSSpawnSite = sites.get(StringName(point.name))
		if site != null:
			site.enabled = point.enabled
			site.team = stack._side_of_tags(point.tags)


## The tag of the side that may use spawn [param i] of the map now, empty for none. A spawn without an entity keeps the map's.
func side_at(i: int) -> StringName:
	var from: GSMapTeamSpawn = _entities.get(i)
	return TAGS.get(from.side(), &"") if from != null else game.map.spawn_tag(i)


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
