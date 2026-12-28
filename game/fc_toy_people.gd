extends RefCounted

## The players against the map's loose toys (balls, cones), the whole roster a call: gs-sim reads where everybody living
## stands off their rows ([code]GSSimLivingPlayers.note_walkers[/code]) and gs-props pushes the toys they walk into;
## [code]GSSimToyShots[/code] finds the toys the tick's shots meet.

const FcSideLoops := preload("fc_side_loops.gd")
const FcHordeRows := preload("fc_horde_rows.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")

var _walkers: Object = FcSideLoops.make_native(&"GSSimLivingPlayers", &"note_walkers")
var _shots: Object = FcSideLoops.make_native(&"GSSimToyShots", &"met")


## Everybody living in [param game] against [param toys]; nobody without this tick's rows ([param table]).
func push(game: Object, toys: GSPropBodyBox, table: Object) -> void:
	if table == null or _walkers == null:
		return
	var stand := FcPlayerTunables.stand_height_m()
	var duck := FcPlayerTunables.crouch_height_m()
	# A row written after the motor batch (a respawn) is brought up to date once; without one, the values last known serve.
	if not _walkers.note_walkers(table, stand, duck) and FcHordeRows.push_stale(game):
		_walkers.note_walkers(table, stand, duck)
	var feet: PackedVector3Array = _walkers.walker_feet()
	var _pushed := toys.push_all(feet, _walkers.walker_velocities(), PackedFloat64Array([FcPlayerTunables.radius_m()]), _walkers.walker_heights())


## The first toy along each pellet of [param shots], nearer than any wall ([param wall_mask]), pushed as gs-props' `shot` does.
func shoot(toys: GSPropBodyBox, shots: Array[GSShot], wall_mask: int) -> void:
	if _shots == null or not toys.authoritative or not toys.rules.enabled or not toys.is_inside_tree():
		return
	var space := toys.get_world_3d().direct_space_state
	var met: Array = _shots.met(space, shots, wall_mask | toys.loose_layer | toys.solid_layer)
	for i in range(0, met.size(), 4):
		var _index := toys.shot(met[i], met[i + 1], met[i + 2], met[i + 3])
