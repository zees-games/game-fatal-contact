extends RefCounted

## The goal each player is nearest to and the seconds each has played, in gs-sim ([code]GSSimGoals[/code]). `fc_progress.gd`
## writes a value or an unlock when it changes; its own walks are the fallback.

const FcSideLoops := preload("fc_side_loops.gd")
const CLASS := &"GSSimGoals"

var _native: Object = null
var _asked := false
## Stat name to its small number, the stats some goal counts and no others.
var _stats: Dictionary[StringName, int] = {}
## Player id to the progress object they were seated from; another object (a new session) seats them again.
var _seats: Dictionary[int, GSAchievementProgress] = {}
var _earnable: Dictionary[StringName, int] = {}
var _clocked := false


## Whether the native table answers, with [param playtime] moved in or out when the switch changed.
func on(playtime: Dictionary) -> bool:
	if not _asked and FcSideLoops.progress_goals:
		_asked = true
		_native = FcSideLoops.create(true, CLASS)
	var want := _native != null and FcSideLoops.progress_goals
	if want != _clocked:
		_clocked = want
		for id: int in playtime:
			if want:
				_native.set_played(id, float(playtime[id]))
			else:
				playtime[id] = _native.played(id)
				_native.stop(id)
	return want


## The nearest goal's catalogue index and what is held of it; `(-1, 0)` for none.
func nearest(id: int, catalogue: GSAchievementCatalogue, progress: GSAchievementProgress) -> Vector2i:
	if _seats.get(id) != progress:
		_seat(id, catalogue, progress)
	return _native.nearest(id)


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
	if _clocked:
		_native.stop(id)


func set_played(id: int, seconds: float) -> void:
	_native.set_played(id, seconds)


func played(id: int) -> float:
	return _native.played(id)


## Counts [param delta] for everybody; the players who now hold a whole second.
func tick(delta: float) -> PackedInt64Array:
	return _native.tick(delta)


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


## The goals [method challenge_for] would weigh, in its order.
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


## The achievement a player is nearest to, as the HUD's challenge bar: an index into
## [method FcAwards.catalogue] and how far along it they are, or -1 when there is none.
##
## [b]Chosen, not configured:[/b] the locked, unhidden achievement with one counting rule that
## the player has the most of, by fraction. The video's "Get 30 sniper kills (11/30)" is what
## a player should be one push from, and that is whichever goal they are already closest to.
static func challenge_for(catalogue: GSAchievementCatalogue, progress: GSAchievementProgress) -> Array:
	var best := -1
	var best_fraction := -1.0
	var best_value := 0

	for i in catalogue.achievements.size():
		var a: GSAchievement = catalogue.achievements[i]

		if a.hidden or a.secret or a.requirements.size() != 1 or progress.is_unlocked(a.id):
			continue

		var rule: GSAchievementRule = a.requirements[0]

		if rule.op != GSAchievementRule.Op.AT_LEAST or rule.value <= 1.0:
			continue

		var held := progress.value_of(rule.stat)
		var fraction := held / rule.value

		if fraction < 1.0 and fraction > best_fraction:
			best = i
			best_fraction = fraction
			best_value = int(held)

	return [best, best_value]
