extends "res://addons/gs_player_char/nodes/gs_humanoid_arm_pose.gd"
## A body's arms with nothing in the left hand: its fingers hang half curled, as a hand at rest does. The shared pose closes both hands by one
## share, so the hand beside a held grenade was as open as the grenade is wide, and flat with the fingers spread on a body holding nothing.

## How far the empty left hand closes, of a whole fist.
const FREE_HAND := 0.6


func _init() -> void:
	free_hand = FREE_HAND


## Holds a blade or grenade up in front of the figure, until it plays a strike.
func hold_up() -> void:
	ready_pose = true
	gives_way = true
