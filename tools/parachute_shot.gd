extends SceneTree

const FcMap := preload("../maps/fc_map.gd")
const FcMapLighting := preload("../maps/fc_map_lighting.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcParachuteView := preload("../game/fc_parachute_view.gd")
const AwWeaponIds := preload("../addons/fc_weapons/content/aw_weapon_ids.gd")

## The parachute as another player sees it (front, side, back, high), as the wearer looks around under it, and what it
## does after the landing. Writes `screenshots/parachute/<nn>_<name>.png`. Needs xvfb-run.
## Usage: `tools/parachute_shot.sh`

const OUT_DIR := "screenshots/parachute"
const HEIGHT := 9.0


## Stands in for the client the view asks who is under a canopy.
class Crowd extends RefCounted:
	var list: Array[FcPlayer] = []

	func players() -> Array[FcPlayer]:
		return list


class Client extends RefCounted:
	var game: Crowd = Crowd.new()
	var player: FcPlayer = null


class Presentation extends Node:
	var client: Client = Client.new()


var _player: FcPlayer = null
var _cam: Camera3D = null
var _cases: Array[Array] = []
var _clock := 0.0
var _landed := false
var _gliding := false
var _view: Node3D = null


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var map: FcMap = FcMap.dm_box()
	root.add_child(map.to_scene())
	root.add_child(FcMapLighting.build(map))
	_player = FcPlayer.new()
	_player.name = "Them"
	_player.setup(FcPlayer.Mode.HEADLESS, map, 8, "Them")
	root.add_child(_player)
	_player.spawn(Transform3D(Basis(), Vector3(0.0, HEIGHT, 0.0)), 0)
	_player.attach_body_mesh(Color(0.8, 0.3, 0.2))
	_player.give_default_loadout()
	# A wearer holds the sidearm, as the gear makes them.
	_player.hold(AwWeaponIds.SLOT_SIDEARM)
	_player.controller.teleport(Vector3(0.0, HEIGHT, 0.0), 0.0, 0.0)
	var presentation := Presentation.new()
	presentation.client.game.list.append(_player)
	root.add_child(presentation)
	_view = FcParachuteView.new()
	_view.presentation = presentation
	root.add_child(_view)
	_cam = Camera3D.new()
	_cam.fov = 75.0
	root.add_child(_cam)
	_cam.current = true
	var mid := Vector3(0.0, HEIGHT + 2.5, 0.0)
	# [seconds, name, camera position, looked at]
	_cases = [
		[0.25, "01_opening.png", Vector3(6.0, HEIGHT + 2.0, -6.0), mid],
		[1.2, "02_front.png", Vector3(0.0, HEIGHT + 2.0, -8.0), mid],
		[1.3, "03_side.png", Vector3(8.0, HEIGHT + 2.0, 0.0), mid],
		[1.4, "04_back.png", Vector3(0.0, HEIGHT + 3.0, 8.0), mid],
		[1.5, "05_above.png", Vector3(3.0, HEIGHT + 9.0, 5.0), mid],
		[1.6, "06_close.png", Vector3(1.6, HEIGHT + 1.8, -2.4), Vector3(0.0, HEIGHT + 1.4, 0.0)],
		[1.7, "07_own_ahead.png", Vector3(0.0, HEIGHT + 1.6, 0.0), Vector3(0.0, HEIGHT + 1.6, -10.0), true],
		[1.8, "08_own_up.png", Vector3(0.0, HEIGHT + 1.6, 0.0), Vector3(0.0, HEIGHT + 6.0, -1.5), true],
		[1.9, "09_own_down.png", Vector3(0.0, HEIGHT + 1.6, 0.0), Vector3(0.0, HEIGHT - 3.0, -2.0), true],
		[2.8, "10_landing.png", Vector3(6.0, 3.0, -5.0), Vector3(0.0, 1.0, 0.0)],
		[3.8, "11_heap.png", Vector3(5.0, 3.0, -4.0), Vector3(0.0, 0.5, 1.0)],
		[5.6, "12_lifting.png", Vector3(9.0, 4.0, -8.0), Vector3(0.0, 3.0, 0.0)],
		[7.0, "13_drifting.png", Vector3(11.0, 5.0, -10.0), Vector3(0.0, 4.0, 0.0)],
	]


func _process(delta: float) -> bool:
	_clock += delta
	# The extra modes are registered once the player is in the running tree, not during _initialize.
	if not _gliding:
		_gliding = true
		_player.controller.state.mode = _player.chute.mode_id
	_player.view_now = null
	_player.present(delta)
	if not _landed and _clock > 2.0:
		_landed = true
		# The pit's middle is a raised dais: stand on it, not inside it.
		var state := _player.controller.state
		var hit := _player.controller.motor.probe(state, Vector3(0.0, 6.0, 0.0), Vector3.DOWN * 8.0)
		_player.controller.teleport(Vector3(0.0, 6.0 - 8.0 * hit.fraction + 0.02, 0.0), 0.0, 0.0)
		_player.controller.state.mode = GSFpsState.Mode.GROUND
	if _cases.is_empty():
		return true
	var next: Array = _cases[0]
	var own: bool = next[4] if next.size() > 4 else false
	if _player.body_mesh != null:
		_player.body_mesh.visible = not own
	var at: Vector3 = next[2]
	var target: Vector3 = next[3]
	_cam.look_at_from_position(at, target, Vector3.UP)
	if _clock < float(next[0]):
		return false
	_cases.pop_front()
	_shoot(next)
	return false


func _shoot(next: Array) -> void:
	# A frame without a canopy shows nothing worth judging.
	if _view.get_child_count() < 2 and float(next[0]) < 4.0:
		push_error("no canopy for ", next[1])
		quit(1)
		return
	root.get_texture().get_image().save_png(OUT_DIR.path_join(next[1]))
	print("wrote ", next[1])
