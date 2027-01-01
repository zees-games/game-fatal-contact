extends RefCounted

## The goal each player is nearest to and the seconds each has played, in gs-sim ([code]GSSimGoals[/code]). `fc_progress.gd`
## writes a value or an unlock when it changes.

const FcSideLoops := preload("fc_side_loops.gd")
const CLASS := &"GSSimGoals"

var _native: Object = FcSideLoops.make_native(CLASS, &"ticker")
## Stat name to its small number, the stats some goal counts and no others.
var stats: Dictionary[StringName, int] = {}
## Player id to the progress object they were seated from; another object (a new session) seats them again.
var _seats: Dictionary[int, GSAchievementProgress] = {}
var _earnable: Dictionary[StringName, int] = {}


## The HUD's challenge bar: an index into [method FcAwards.catalogue] and what is held of it, `(-1, 0)` for none.
## [b]Chosen, not configured:[/b] the locked, unhidden, one-rule achievement the player is closest to by fraction.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func nearest(id: int, catalogue: GSAchievementCatalogue, progress: GSAchievementProgress) -> Vector2i:
	if _native != null and _seats.get(id) != progress:
		_seat(id, catalogue, progress)
	return _native.nearest(id) if _native != null else Vector2i(-1, 0)


## Every stat written from here on moves the goals and the challenge bar of [param host]'s players, in gs-sim.
func follow(tracker: Object, host: Node) -> void:
	if _native != null:
		tracker.connect(&"recorded", Callable(_native, &"recorded").bind(host))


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
	for stat in stats:
		_native.hold(id, stats[stat], progress.value_of(stat))
	for achievement in _earnable:
		if progress.is_unlocked(achievement):
			_native.earn(id, _earnable[achievement])


## The locked, unhidden, one-rule goals, in the catalogue's order.
# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
func _read(catalogue: GSAchievementCatalogue) -> void:
	for i in catalogue.achievements.size():
		var a: GSAchievement = catalogue.achievements[i]
		if a.hidden or a.secret or a.requirements.size() != 1:
			continue
		var rule: GSAchievementRule = a.requirements[0]
		if rule.op != GSAchievementRule.Op.AT_LEAST or rule.value <= 1.0:
			continue
		if not stats.has(rule.stat):
			stats[rule.stat] = stats.size()
		_earnable[a.id] = i
		_native.add_goal(i, stats[rule.stat], rule.value)
