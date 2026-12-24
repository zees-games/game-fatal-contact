extends "res://addons/gs_bot/runtime/gs_bot_spacing.gd"

## A mod's spacing for headless_team_spawn: loaded by path there, so the suite still parses beside a gs-bot without the base.


func nudge(_move: Vector2, _yaw: float, _push: Vector3) -> Vector2:
	return Vector2(0.25, 0.5)
