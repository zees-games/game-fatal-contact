extends "fc_bots_world.gd"

## What kind of gun a weapon slot holds, for the gun a bot picks (gs-sim's GSSimRosterBots: reach, ammo to pay for a shot, the
## primary before the sidearm).


## 1 for a primary or heavy, 2 for a sidearm, 0 for what is not a gun (melee, throwables).
static func _gun_kind(slot: int) -> int:
	var rank := FcContent.give_rank(slot)
	if rank == 0 or rank == 3:
		return 0
	return 2 if rank == 2 else 1
