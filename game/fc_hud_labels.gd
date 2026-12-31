@tool
extends "fc_hud_objective.gd"

func _live() -> bool:
	return player != null and is_instance_valid(player)


## [param team]'s colour, or transparent when it is no side (a free-for-all, nobody).
func _team_colour(team: int) -> Color:
	if team <= 0 or game == null:
		return Color(0, 0, 0, 0)
	var mode := game.displayed_mode()
	if mode == null or not mode.is_team_mode():
		return Color(0, 0, 0, 0)
	var side := game.team_def(team)
	return side.colour if side != null else Color(0, 0, 0, 0)


## A name's colour in the feed: gold for you, the side's colour in a team mode, else white.
func _name_colour(key: String, team: int, me: String) -> Color:
	if key == me and me != "":
		return GOLD
	var side := _team_colour(team)
	return side.lightened(0.35) if side.a > 0.0 else Color(0.95, 0.96, 0.98)


## What the ammunition counter shows for [param who]: the magazine, or for a weapon that
## has none, what is left in its pool. Static so a suite can ask it without a HUD.
static func rounds_in_hand(who: FcPlayer) -> int:
	if who == null or who.arsenal == null:
		return 0

	var slot := who.arsenal.current()

	if slot == null:
		return 0

	if slot.def.magazine > 0:
		return slot.magazine

	if slot.def.ammo_type == &"":
		return 0

	return who.arsenal.ammo().count(slot.def.ammo_type)


## The line over the counter: the weapon's name and, for one with a magazine, the reserve.
## A melee weapon is its name alone.
static func weapon_line(who: FcPlayer) -> String:
	if who == null or who.arsenal == null or not who.is_alive():
		return ""

	var slot := who.arsenal.current()

	if slot == null:
		return ""

	if slot.def.magazine <= 0 or slot.def.ammo_type == &"":
		return slot.def.display_name

	return "%s   %d" % [slot.def.display_name, who.arsenal.ammo().count(slot.def.ammo_type)]
