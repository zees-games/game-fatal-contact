extends RefCounted
## The physics layers a converted map's team barriers (spawn-room doors, team walls) stand on, by the side they stop.
## No physics layout names them, so only the movement of a player on that side meets one: shots, bots' rays and props pass.

const RED_STOPPED := 1 << 23
const BLUE_STOPPED := 1 << 24


## [GSMapWorld]'s [code]layers[/code] option. [param turned]: the map counts its sides the other way round (Day of Defeat).
# hot-script: rules once as a map loads
static func layers(turned: bool) -> Dictionary:
	return {"barrier_2": BLUE_STOPPED if turned else RED_STOPPED, "barrier_3": RED_STOPPED if turned else BLUE_STOPPED}


## The layer that stops the players of [param team_id]; the pair of sides keep their ids in every mode ([code]FcMode.teams[/code]). 0 for everybody else.
static func bit_of(team_id: int) -> int:
	return RED_STOPPED if team_id == 1 else (BLUE_STOPPED if team_id == 2 else 0)
