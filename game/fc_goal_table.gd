extends RefCounted

## The goal each player is nearest to and the seconds each has played, in gs-sim ([code]GSSimGoals[/code]). `fc_progress.gd`
## writes a value or an unlock when it changes.

const FcSideLoops := preload("fc_side_loops.gd")
const CLASS := &"GSSimGoals"

var _native: Object = FcSideLoops.make_native(CLASS, &"ticker")
## Stat name to its small number, the stats some goal counts and no others.
var _stats: Dictionary[StringName, int] = {}
## Player id to the progress object they were seated from; another object (a new session) seats them again.
var _seats: Dictionary[int, GSAchievementProgress] = {}
var _earnable: Dictionary[StringName, int] = {}


## The HUD's challenge bar: an index into [method FcAwards.catalogue] and what is held of it, `(-1, 0)` for none.
## [b]Chosen, not configured:[/b] the locked, unhidden, one-rule achievement the player is closest to by fraction.
func nearest(id: int, catalogue: GSAchievementCatalogue, progress: GSAchievementProgress) -> Vector2i:
	if _native != null and _seats.get(id) != progress:
		_seat(id, catalogue, progress)
	return _native.nearest(id) if _native != null else Vector2i(-1, 0)


## A stat of a seated player was written.
func wrote(id: int, stat: StringName) -> void:
	if _seats.has(id) and _stats.has(stat):
		_native.hold(id, _stats[stat], _seats[id].value_of(stat))


func earned(id: int, achievement: StringName) -> void:
	if _seats.has(id) and _earnable.has(achievement):
		_native.earn(id, _earnable[achievement])


func leave(id: int) -> void:
	if _seats.erase(id):
		_native.unseat(id)
	if _native != null:
		_native.stop(id)


func set_played(id: int, seconds: float) -> void:
	if _native != null: _native.set_played(id, seconds)


func played(id: int) -> float:
	return _native.played(id) if _native != null else 0.0


## The node that counts everybody's playtime each frame and has [param host] file a player's whole seconds; null without the library.
func ticker(host: Node) -> Node:
	return _native.ticker(host) if _native != null else null


func _seat(id: int, catalogue: GSAchievementCatalogue, progress: GSAchievementProgress) -> void:
	if _earnable.is_empty():
		_read(catalogue)
	_native.seat(id)
	_seats[id] = progress
	for stat in _stats:
		_native.hold(id, _stats[stat], progress.value_of(stat))
	for achievement in _earnable:
		if progress.is_unlocked(achievement):
			_native.earn(id, _earnable[achievement])


## The locked, unhidden, one-rule goals, in the catalogue's order.
func _read(catalogue: GSAchievementCatalogue) -> void:
	for i in catalogue.achievements.size():
		var a: GSAchievement = catalogue.achievements[i]
		if a.hidden or a.secret or a.requirements.size() != 1:
			continue
		var rule: GSAchievementRule = a.requirements[0]
		if rule.op != GSAchievementRule.Op.AT_LEAST or rule.value <= 1.0:
			continue
		if not _stats.has(rule.stat):
			_stats[rule.stat] = _stats.size()
		_earnable[a.id] = i
		_native.add_goal(i, _stats[rule.stat], rule.value)
