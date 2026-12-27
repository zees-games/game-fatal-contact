extends RefCounted

## The bots' contact table ([code]GSBotWorld.set_rows[/code]), handed over whole from gs-sim's contact build so senses() does
## not pack it again. The columns are what [code]GSBotWorld.rows_of[/code] makes of the same contacts. See gs-bot's
## docs/native-bot-brain.md.

var _sensed: Array = []
var _ids := PackedInt64Array()
var _points := PackedVector3Array()
var _teams := PackedInt32Array()
var _alive := PackedByteArray()
var _eyes := PackedVector3Array()
var _positions := PackedVector3Array()


## The whole table at once, from gs-sim's contact build ([code]GSSimBotContacts[/code], columns shared copy on write):
## [param sensed] and [param ids] in its order.
func take_cols(sensed: Array, ids: PackedInt64Array, points: PackedVector3Array, teams: PackedInt32Array,  # perf-lint: allow untyped_array gs-sim takes a plain VarArray
		alive: PackedByteArray, eyes: PackedVector3Array, positions: PackedVector3Array) -> void:
	_sensed = sensed
	_ids = ids
	_points = points
	_teams = teams
	_alive = alive
	_eyes = eyes
	_positions = positions


## No contacts: gs-sim built none this tick.
func clear() -> void:
	take_cols([], PackedInt64Array(), PackedVector3Array(), PackedInt32Array(), PackedByteArray(), PackedVector3Array(),
			PackedVector3Array())


## Hands the table to [param world] for [param version] (its contacts_version).
func hand(world: GSBotWorld, version: int) -> void:
	world.set_rows(version, _sensed, _ids, _points, _teams, _alive, _eyes, _positions)
