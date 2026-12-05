extends Node

const FcPresentation := preload("../game/fc_presentation.gd")

## The use key in a real window: the real offline client with the mouse truly captured (no
## `mouse_capture_override`), a foreign weapon on the floor in front of the player, and E
## injected through Input for 1, 3 and 6 frames. Prints whether each tap took the weapon.
##
## [codeblock]
## godot --path . res://tools/use_key_probe.tscn
## [/codeblock]


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	var _scratch := FcPresentation.use_scratch_settings("use_key_probe")
	_run.call_deferred()


func _key(down: bool) -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_E
	ev.physical_keycode = KEY_E
	ev.pressed = down
	Input.parse_input_event(ev)


func _run() -> void:
	var client: Node = (load("res://game/fc.tscn") as PackedScene).instantiate()
	client.set("force_offline", true)
	add_child(client)
	var spin := 0.0
	while spin < 40.0:
		await get_tree().create_timer(0.25).timeout
		spin += 0.25
		var g = client.get("game")
		var p = client.get("player")
		if g != null and p != null and p.is_alive() and g.match_node != null and g.match_node.state == GSMatch.State.LIVE:
			break
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await get_tree().create_timer(0.5).timeout
	var game = client.get("game")
	var player = client.get("player")
	print("PROBE mouse_mode=", Input.mouse_mode, " drives_view=", client.call("mouse_drives_view"), " drops_allowed=", game.weapon_drops_allowed(), " fps=", Engine.get_frames_per_second())
	var have: StringName = player.arsenal.current_id() if player.arsenal.has_method("current_id") else &""
	var ids: Array = AwWeaponArtTable.table().keys()
	ids.sort()
	for frames in [1, 3, 6]:
		game.weapon_drops.clear()
		var foreign: StringName = &""
		for w in ["smg", "shotgun", "pistol", "hatchet"]:
			if ids.has(StringName(w)):
				foreign = StringName(w)
				break
		var at: Vector3 = player.muzzle_position() + player.aim_direction() * 1.5
		var id: int = game.weapon_drops.spawn({"id": foreign, "magazine": 5, "reserve": 5}, at, Vector3.ZERO, 22)
		game.weapon_drops.rules.pickup_delay = 0.0
		await get_tree().create_timer(0.6).timeout
		var info: Dictionary = game.weapon_drops.prompt_for(player.arsenal, player.muzzle_position(), player.aim_direction(), player, 0)
		print("PROBE before tap=", frames, "f have=", have, " foreign=", foreign, " prompt=", info)
		_key(true)
		for _f in frames:
			await get_tree().process_frame
		_key(false)
		await get_tree().create_timer(0.8).timeout
		print("PROBE tap=", frames, "f taken=", not game.weapon_drops.has_drop(id), " pressed_now=", Input.is_action_pressed(&"arena_use"))
	get_tree().quit(0)
