extends Control

## The Javelin's and Stinger's lock: held on an enemy vehicle long enough, the authority is told and the shot homes.
## The cone is gs-sim's (`GSSimSeeker.lock`, one call a physics tick while a launcher is in hand).

const FcEvents := preload("fc_events.gd")
const FcGadgets := preload("fc_gadgets.gd")

## Seconds on one mark to lock.
const LOCK_SECONDS := 1.5
## Half the lock cone, 6 degrees.
const COS_HALF := 0.9945
## A held lock is told again this often, within the server's [constant FcGadgets.LOCK_SECONDS].
const TELL_MSEC := 3000

## The client node, for its `game` and `bridge`.
var client: Node = null
var hud: Node = null

var game: Node:
	get: return client.game if client != null else null
var bridge: Node:
	get: return client.bridge if client != null else null

var _seeker: Object = null
var _locked := 0
var _progress := 0.0
var _told_at := 0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_preset(PRESET_FULL_RECT)
	_seeker = ClassDB.instantiate(FcGadgets.CLASS) if ClassDB.class_exists(FcGadgets.CLASS) else null
	set_physics_process(_seeker != null)


func _physics_process(_delta: float) -> void:
	var weapon := _launcher()
	if weapon.is_empty():
		if _progress > 0.0 or _locked != 0:
			_seeker.call(&"forget", 0)
			# Not told: the shot that emptied the hand may still be on its way.
			_locked = 0
			_progress = 0.0
			queue_redraw()
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var points := PackedVector3Array()
	var ids := PackedInt64Array()
	var side: int = game.team_of(hud.player.player_id)
	for vehicle: Object in game.vehicles.all_vehicles():
		if vehicle.node == null or (weapon == &"stinger" and not game.vehicles._flies(vehicle)) or _ours(vehicle, side):
			continue
		points.append(vehicle.node.global_position)
		ids.append(vehicle.instance_id)
	var need := int(LOCK_SECONDS * Engine.physics_ticks_per_second)
	var found: int = _seeker.call(&"lock", 0, camera.global_position, -camera.global_basis.z, COS_HALF, FcGadgets.LOCK_RANGE, points, ids, need)
	var progress: float = _seeker.call(&"progress", 0, need)
	var now := Time.get_ticks_msec()
	var mark := maxi(0, found)
	if mark != _locked or (mark != 0 and now - _told_at >= TELL_MSEC):
		_locked = mark
		_told_at = now
		var writer := GSNetWriter.new()
		writer.write_varint(mark)
		_tell(writer.to_bytes())
	if progress != _progress:
		_progress = progress
		queue_redraw()


## To the server; an offline match has no bridge and this game is the authority, so it takes the mark itself.
func _tell(body: PackedByteArray) -> void:
	if bridge != null:
		bridge.send_request(FcEvents.Ask.LOCK, body)
	elif game.is_authority:
		game.projectiles.gadgets.asked(hud.player.player_id, GSNetReader.new(body))


## The guided launcher in the local player's hands, or empty.
func _launcher() -> StringName:
	if hud == null or game == null or game.vehicles == null:
		return &""
	var player: Object = hud.player
	if player == null or not is_instance_valid(player) or not player.is_alive() or player.arsenal == null:
		return &""
	var slot: GSWeaponSlot = player.arsenal.current()
	return slot.def.id if slot != null and FcGadgets.SEEKERS.has(slot.def.id) else &""


func _ours(vehicle: Object, side: int) -> bool:
	for rider: StringName in vehicle.occupants.values():
		var id := String(rider).to_int()
		if id == hud.player.player_id or (side > 0 and game.team_of(id) == side):
			return true
	return false


func _draw() -> void:
	if _progress <= 0.0:
		return
	var centre := size * 0.5
	var colour := Color(1.0, 0.25, 0.2) if _locked != 0 else Color(1.0, 0.85, 0.3)
	draw_arc(centre, 34.0, -PI * 0.5, -PI * 0.5 + TAU * _progress, 48, colour, 3.0, true)
	var font := get_theme_default_font()
	draw_string(font, centre + Vector2(-60.0, 58.0), "LOCKED" if _locked != 0 else "LOCKING", HORIZONTAL_ALIGNMENT_CENTER, 120.0, 16, colour)
