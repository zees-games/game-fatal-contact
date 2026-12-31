extends GSGameCheckSuite

const FcViewArms := preload("../game/fc_view_arms.gd")
const FcAmbience := preload("../game/fc_ambience.gd")
const FcAvatars := preload("../game/fc_avatars.gd")
const FcAwards := preload("../game/fc_awards.gd")
const FcEvents := preload("../game/fc_events.gd")
const FcClient := preload("../game/fc_client.gd")
const FcGame := preload("../game/fc_game.gd")
const FcBindings := preload("../game/fc_bindings.gd")
const FcBrowser := preload("../game/fc_browser.gd")
const FcHud := preload("../game/fc_hud.gd")
const FcKillcamBodies := preload("../game/fc_killcam_bodies.gd")
const FcMenus := preload("../game/fc_menus.gd")
const FcMode := preload("../game/fc_mode.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPropShadows := preload("../maps/fc_prop_shadows.gd")
const FcParty := preload("../game/fc_party.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPresentation := preload("../game/fc_presentation.gd")
const FcVote := preload("../game/fc_vote.gd")

## Settings, audio, effects, the console and the private-match party.
##
## [codeblock]
## godot --headless --path . res://examples/headless_presentation.tscn
## [/codeblock]
##
## [b]None of this is reachable from `headless_match` or `dedicated`.[/b] The first plays
## a whole deathmatch with no client in it; the second boots a real server and never
## connects one. That is exactly the shape this game has already been bitten by — its
## module looked a session up by the wrong key and **nobody could ever join a dedicated
## Fatal Contact server**, silently, while `dedicated.tscn` passed its twenty-one checks
## throughout, because it never connected a client.
##
## Exits non-zero on any failure.

const SECTIONS := 44
const CHECKS := 589

var _entered := 0
var _completed := 0
var _skipped := 0


## The player's own settings file as it was before this run: its modification time, or -1
## for none. Checked at the end; see [method FcPresentation.use_scratch_settings].
var _player_file_was: int = -1


## A presentation layer, set up. [param console] builds its console with no menu, which is what a suite that wants the console alone needs; the client
## builds it after its menu ([method FcPresentation.build_console]). When the player's own settings document was last written, or -1 when there is
## none.
static func _player_file_stamp() -> int:
	var path := ProjectSettings.globalize_path(FcPresentation.PLAYER_SETTINGS).path_join("game_fatal_contact.local.json")
	return FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else -1


func _make(console: bool = true) -> FcPresentation:
	var p := FcPresentation.new()
	p.name = "P%d" % _entered
	add_child(p)
	p.setup()
	if console:
		var _built := p.build_console()
	return p


## One frame of [param p] seen from [param eye] along [param forward], in the client frame's order (gs-sim runs it in a match).
func _present(p: FcPresentation, delta: float, eye: Vector3, forward: Vector3) -> void:
	p.audio.listener_position = eye
	p.fx.viewer_position = eye
	p.fx.viewer_forward = forward
	p.fx.advance(delta)
	p.blood.advance(delta)


## Gore is on by default, and off live (no restart) takes the blood and nothing else.
func _check_gore_toggle(p: FcPresentation, eye: Vector3, aim: Vector3, dead: Transform3D, drawn: Dictionary) -> void:
	_check(p.settings.get_bool(&"gore", false) and p.settings.schema.has(&"gore"), "gore is declared and on by default")
	p.settings.set_value(&"gore", false)
	drawn.clear()
	_present(p, 0.016, eye, aim)
	p.on_died(dead)
	_present(p, 0.016, eye, aim)
	var _slab_back := _slab(Vector3(0.0, 0.0, -5.0), aim)
	await get_tree().physics_frame
	await get_tree().physics_frame
	p.on_used(_outcome(eye, aim, [Vector3(0.0, 0.0, -5.0)]))
	_check(drawn.get(&"death_burst") == null, "gore off: a death draws no blood")
	_check(drawn.get(&"bullet_hole") != null, "and gore off still leaves the bullet holes", str(drawn.keys()))
	var gore_saved := p.settings.flush()
	var p_gore := _make(false)
	_check(gore_saved.ok and not p_gore.settings.get_bool(&"gore", true), "gore off is persisted and read back by the next start")
	p_gore.settings.set_value(&"gore", true)
	var _gf := p_gore.settings.flush()
	p_gore.queue_free()
	await _test_decals_need_a_surface(p, eye, aim)


## A 4 m square slab whose face is at [param at], facing back along [param aim]: what a hole needs to sit on.
func _slab(at: Vector3, aim: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.0, 4.0, 0.4)
	shape.shape = box
	body.add_child(shape)
	add_child(body)
	var up := Vector3.RIGHT if absf(aim.normalized().dot(Vector3.UP)) > 0.99 else Vector3.UP
	body.global_transform = Transform3D(Basis.looking_at(aim, up), at + aim.normalized() * 0.2)
	return body


func _outcome(from: Vector3, aim: Vector3, impacts: Array[Vector3]) -> GSWeaponOutcome:
	var out := GSWeaponOutcome.new()
	out.used = true
	var shot := GSShot.new()
	shot.weapon_id = &"rifle"
	shot.origin = from
	shot.direction = aim
	shot.impacts = impacts
	out.add_shot(shot)
	return out


## How wide [param hole]'s decal is across the surface, or -1 without one.
func _hole_across(hole: Variant) -> float:
	if not hole is Node:
		return -1.0
	var decals := (hole as Node).find_children("*", "Decal")
	return (decals[0] as Decal).size.x if not decals.is_empty() else -1.0


## Whether [param hole] holds a [Decal] whose projection (its -Y) runs along [param aim].
func _projects_along(hole: Variant, aim: Vector3) -> bool:
	if not hole is Node:
		return false
	var decals := (hole as Node).find_children("*", "Decal")
	if decals.is_empty():
		return false
	var decal := decals[0] as Decal
	return (-decal.global_basis.y).dot(aim.normalized()) > 0.99


## A key or mouse button down or up, through `Input`, so `Input.is_action_pressed` sees it.
static func _press(event: InputEvent, down: bool) -> void:
	if event is InputEventKey:
		(event as InputEventKey).pressed = down
	elif event is InputEventMouseButton:
		(event as InputEventMouseButton).pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()


static func _key_event(text: String, down: bool) -> InputEventKey:
	var key := GSInputBinding.from_text(text) as InputEventKey
	key.pressed = down
	return key


## The loadout is filed per site account: two accounts differ, a guest is "local", and a
## sign-in or sign-out mid-session re-keys it.
func _check_loadout_accounts(client: FcClient) -> void:
	var menu: Object = client.loadout_menu
	if not _check(menu != null, "the client has a loadout menu to key"):
		return
	_check(menu.get(&"remember_account") == "local", "with no auth client in the registry the loadout is filed under local")
	var bare := Node.new()
	_check(FcClient.loadout_account_key(null) == "local" and FcClient.loadout_account_key(bare) == "local",
		"no auth, or an auth with no account_key, is local")
	bare.free()
	var auth := FakeAuth.new()
	add_child(auth)
	client.follow_account(auth)
	_check(menu.get(&"remember_account") == "local", "a guest (signed out) is local")
	auth.key = "backbone:alice"
	auth.signed_in.emit(null)
	var alice: String = str(menu.get(&"remember_account"))
	auth.key = "backbone:bob"
	auth.signed_in.emit(null)
	var bob: String = str(menu.get(&"remember_account"))
	_check(alice == "backbone:alice" and bob == "backbone:bob" and alice != bob,
		"two accounts on one machine are filed apart", "%s / %s" % [alice, bob])
	auth.key = ""
	auth.signed_out.emit()
	_check(menu.get(&"remember_account") == "local", "signing out falls back to local")
	_check(not str(menu.get(&"remember_account")).contains("token"), "and no key is ever a token")
	client.follow_account(null)
	remove_child(auth)
	auth.free()


## The crosshair, down the sights: hip draws it, aimed hides it, released brings it back.
func _check_crosshair_sights(client: FcClient, me: FcPlayer, game: FcGame) -> void:
	var hud: FcHud = client.hud
	var hands: AwViewModel = me.weapons.view_model() as AwViewModel if me.weapons != null else null
	me.arsenal.select(AwWeaponIds.SLOT_PRIMARY, game.current_tick())
	for _i in 30:
		await get_tree().process_frame
	if _check(hud != null and hud.crosshair != null and hands != null, "the HUD has a crosshair and the player hands"):
		hud.present_body()
		hud.crosshair.follow_aim(1.0)
		var hip := hud.crosshair.aim_opacity
		# Fully raised, as the view model's ramp leaves it (set directly: headless has no pointer).
		hands.set(&"_aim_fraction", 1.0)
		hud.present_body()
		hud.crosshair.follow_aim(1.0)
		var aimed := hud.crosshair.aim_opacity
		hands.set(&"_aim_fraction", 0.0)
		hud.present_body()
		hud.crosshair.follow_aim(0.016)
		var easing := hud.crosshair.aim_opacity
		hud.crosshair.follow_aim(1.0)
		_check(easing > 0.0 and easing < 1.0, "lowering the gun fades the crosshair back rather than snapping it", "%.2f" % easing)
		_check(hip > 0.99 and aimed < 0.01 and hud.crosshair.aim_opacity > 0.99,
			"the crosshair is drawn at the hip, gone down the sights, and back after",
			"hip %.2f, aimed %.2f (fraction %.2f, scoped %s), after %.2f" % [hip, aimed, hands.aim_fraction(), hands.is_scoped(), hud.crosshair.aim_opacity])
		# Full-screen scope: the feed and slot list give way to it, and come back when it lowers.
		if hud.scope != null and hands.has_scope():
			hud.scope.mode = 2
			hands.set(&"_aim_fraction", 1.0)
			hud.present_body()
			hud.present_gear()
			_check(not hud.feed.visible and (hud.slots == null or not hud.slots.visible),
				"the kill feed and slot list are hidden over the full-screen scope")
			hands.set(&"_aim_fraction", 0.0)
			hud.present_body()
			hud.present_gear()
			_check(hud.feed.visible, "and the kill feed is back with the scope down")
		me.health.alive = false
		hud.crosshair.call(&"_process", 0.016)
		_check(not hud.crosshair.is_shown(), "a dead player's crosshair is not drawn")
		me.health.alive = true
		hud.crosshair.call(&"_process", 0.016)
		_check(hud.crosshair.is_shown(), "and it is back once alive")


func _section(title: String) -> void:
	_entered += 1
	print("")
	print("-- %s" % title)


func _done() -> void:
	_completed += 1


## What the two flags `headless_net` delivers turn into on a client: a beacon that rings
## and pings, and a screen that goes dark. Nothing here can say they LOOK right — that is
## `tools/screenshot.sh --admin` — but it can say they are built, that they come and go
## with the flag, and that the ping happens once a period rather than once a frame.
static func _shrunk_bones(player: FcPlayer) -> int:
	if player.figure == null or player.figure.skeleton() == null:
		return -1
	var skel: Skeleton3D = player.figure.skeleton()
	var n := 0
	for i in skel.get_bone_count():
		if skel.get_bone_pose_scale(i).x < 0.01:
			n += 1
	return n


## A stand-in rendezvous: the four routes `GSP2PSignallerHttp` speaks, on a real socket,
## answering each request [member delay] frames after it arrives.
##
## [b]The delay is the point.[/b] The other party check here uses the loopback signaller,
## which answers inside the call — and a coroutine that never suspends is
## indistinguishable from a function, so a caller that forgot `await` passes against it.
## A rendezvous that answers frames later is the shape the real one has.
##
## Ported from game-playlot's headless_presentation (d4ff040), on ports 38800-38860
## rather than Playlot's 38700-38760 so the two suites can run at the same time.
class RendezvousStub:
	extends Node

	var port := 0
	var delay := 4
	## An HTTP status to answer everything with instead of 200, to see a refusal arrive.
	var refuse := 0
	## What arrived, in order: `{route, body}`.
	var seen: Array[Dictionary] = []
	## The ids that announced themselves, so a join answers with who is here.
	var present: Array[String] = []

	var _server := TCPServer.new()
	var _open: Array[Dictionary] = []

	func start() -> bool:
		for candidate in range(38800, 38860):
			if _server.listen(candidate, "127.0.0.1") == OK:
				port = candidate
				return true
		return false

	func _exit_tree() -> void:
		_server.stop()

	func _process(_delta: float) -> void:
		while _server.is_connection_available():
			_open.append({"peer": _server.take_connection(), "bytes": PackedByteArray(), "wait": -1})

		for i in range(_open.size() - 1, -1, -1):
			var c: Dictionary = _open[i]
			var peer: StreamPeerTCP = c["peer"]
			peer.poll()
			var available := peer.get_available_bytes()
			if available > 0:
				var got := peer.get_data(available)
				if int(got[0]) == OK:
					# Written back: a packed array is a value, so appending to the one read
					# out of the dictionary appends to a copy and the bytes are lost.
					var buffer: PackedByteArray = c["bytes"]
					buffer.append_array(got[1] as PackedByteArray)
					c["bytes"] = buffer

			if int(c["wait"]) < 0:
				var text := (c["bytes"] as PackedByteArray).get_string_from_utf8()
				var split := text.find("\r\n\r\n")
				if split < 0:
					continue
				var length := 0
				for line in text.substr(0, split).split("\r\n"):
					if line.to_lower().begins_with("content-length:"):
						length = line.get_slice(":", 1).strip_edges().to_int()
				if (c["bytes"] as PackedByteArray).size() < split + 4 + length:
					continue
				var first := text.get_slice("\r\n", 0)
				var target := first.get_slice(" ", 1)
				var route := target.get_slice("?", 0).get_file()
				var body: Variant = JSON.parse_string(text.substr(split + 4)) if length > 0 else {}
				c["route"] = route
				c["body"] = body if body is Dictionary else {}
				seen.append({"route": route, "body": c["body"]})
				c["wait"] = delay
				continue

			if int(c["wait"]) > 0:
				c["wait"] = int(c["wait"]) - 1
				continue

			var answer := _answer(c["route"] as String, c["body"] as Dictionary)
			var status := "200 OK" if refuse == 0 else "".join(PackedStringArray([String.num_int64(refuse), " Refused"]))
			var payload := JSON.stringify(answer).to_utf8_buffer()
			var head := "".join(PackedStringArray(["HTTP/1.1 ", status, "\r\nContent-Type: application/json\r\nContent-Length: ", String.num_int64(payload.size()), "\r\nConnection: close\r\n\r\n"]))
			peer.put_data(head.to_utf8_buffer())
			peer.put_data(payload)
			peer.disconnect_from_host()
			_open.remove_at(i)

	func _answer(route: String, body: Dictionary) -> Dictionary:
		match route:
			"host":
				present.append(body.get("id", "") as String)
				return {}
			"join":
				var here := present.slice(0)
				present.append(body.get("id", "") as String)
				return {"peers": here}
			"poll":
				return {"messages": [], "cursor": 0}
		return {}


## A stand-in for gs-auth's client: the three members the loadout key reads.
class FakeAuth extends Node:
	signal signed_in(identity: Variant)
	signal signed_out()
	var key := ""
	func account_key() -> String:
		return key


## A hole needs a surface (gs-fx 0.3.3): a miss's endpoint is open air, a character walks
## away, and a crate that moves carries its hole with it.
func _test_decals_need_a_surface(p: FcPresentation, eye: Vector3, aim: Vector3) -> void:
	var drawn := {}
	p.fx.spawned.connect(func(id: StringName, node: Node, reason: StringName) -> void:
		drawn[id] = node if node != null else reason
	)
	var air := eye + aim * 60.0
	for draws in [false, true]:
		drawn.clear()
		_present(p, 0.016, eye, aim)
		p.on_used(_outcome(eye, aim, [air]), draws)
		_check(drawn.get(&"bullet_hole") == &"no_surface", "a shot into open air makes no hole (weapon_draws %s)" % draws, str(drawn.get(&"bullet_hole")))
		_check(drawn.get(&"impact_spark") == null, "and no spark floats there either (weapon_draws %s)" % draws)

	var crate := RigidBody3D.new()
	var cshape := CollisionShape3D.new()
	var cbox := BoxShape3D.new()
	cbox.size = Vector3.ONE
	cshape.shape = cbox
	crate.add_child(cshape)
	crate.gravity_scale = 0.0
	add_child(crate)
	crate.global_position = Vector3(0.0, 1.6, -30.0)
	var guard := CharacterBody3D.new()
	var gshape := CollisionShape3D.new()
	gshape.shape = CapsuleShape3D.new()
	guard.add_child(gshape)
	add_child(guard)
	guard.global_position = Vector3(30.0, 1.6, 0.0)
	await get_tree().physics_frame
	await get_tree().physics_frame

	drawn.clear()
	var toward_crate := Vector3.FORWARD
	var face := crate.global_position + Vector3(0.0, 0.0, 0.5)
	p.on_used(_outcome(eye, toward_crate, [face]), true)
	var hole: Variant = drawn.get(&"bullet_hole")
	_check(hole is Node3D, "a shot at a surface makes a hole on the crate", str(hole))
	_check(hole is Node and crate.is_ancestor_of(hole), "and a moving crate carries it: the hole is its child")
	_check(_hole_across(hole) > 0.0 and _hole_across(hole) < 0.1, "a rifle's hole is a few centimetres, not a plate (%.3f m)" % _hole_across(hole))
	var rifle_across := _hole_across(hole)
	for draws in [false, true]:
		drawn.clear()
		var pellets := _outcome(eye, toward_crate, [face])
		pellets.shots[0].weapon_id = &"shotgun"
		p.on_used(pellets, draws)
		_check(_hole_across(drawn.get(&"bullet_hole")) < rifle_across, "a shotgun pellet's hole is smaller than a rifle's (weapon_draws %s, %.3f m)" % [draws, _hole_across(drawn.get(&"bullet_hole"))])
	if hole is Node3D:
		crate.global_position += Vector3(0.0, 2.0, 0.0)
		_check((hole as Node3D).global_position.y > 3.0, "so the hole moves with the crate")

	drawn.clear()
	p.on_used(_outcome(eye, Vector3.RIGHT, [guard.global_position - Vector3(0.5, 0.0, 0.0)]), true)
	_check(drawn.get(&"bullet_hole") == &"no_surface", "a character takes no hole", str(drawn.get(&"bullet_hole")))
	crate.queue_free()
	guard.queue_free()


## The wall the shot hits and a ceiling, solid by the time the shot is taken.
func _walls_for_a_shot(wall: Vector3, aim: Vector3) -> void:
	_slab(wall, aim)
	_slab(Vector3(0.0, 5.0, 0.0), Vector3.UP)
	await get_tree().physics_frame
	await get_tree().physics_frame


## Looking down in first person: the setting picks what is drawn and is kept, the legs are in view,
## and the feet stand on the floor under the eye.
func _test_own_body() -> void:
	_section("Looking down shows your own legs, feet on the floor, as the setting says")
	var p := _make(false)
	var _kept := p.settings.set_value(&"first_person_body", &"legs")
	var _flushed := p.settings.flush()
	var again := _make(false)
	_check(again.settings.get_string(&"first_person_body", "") == "legs", "the choice is saved for the next start")
	var g := FcGame.new()
	g.is_authority = true
	add_child(g)
	var _set := g.setup(FcMap.dm_box())
	var added: GSResult = g.add_player(9, "Nine")
	var me: FcPlayer = added.value if added.ok else null
	if not _check(me != null, "a player to look down from"):
		_done()
		return
	var _camera := me.attach_camera()
	me.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"nine"))
	var client := FcClient.new()
	client.game = g
	client.player = me
	client.presentation = again
	var picks := []
	for choice: StringName in [&"off", &"body", &"auto", &"legs"]:
		var _r := again.settings.set_value(&"first_person_body", choice)
		picks.append(client.own_body_mode())
	_check(picks == [GSPlayerViewRules.BODY_OFF, GSPlayerViewRules.BODY_FULL, GSPlayerViewRules.BODY_LEGS, GSPlayerViewRules.BODY_LEGS],
		"none, whole body, the server's choice (legs) and legs each reach the player", str(picks))
	var _legs_off := again.settings.set_value(GSOwnBodySetting.KEY, false)
	var _body := again.settings.set_value(&"first_person_body", &"body")
	_check(client.own_body_mode() == GSPlayerViewRules.BODY_OFF, "cl_legs off vetoes even the whole-body choice")
	var _legs_on := again.settings.set_value(GSOwnBodySetting.KEY, true)
	var _back := again.settings.set_value(&"first_person_body", &"legs")
	_check(client.own_body_mode() == GSPlayerViewRules.BODY_LEGS, "cl_legs back on restores the choice")
	for _i in 30:
		g.tick()
	me.view_now = Vector2(me.controller.state.yaw, -60.0)
	for _i in 20:
		me.present_own_body(client.own_body_mode())
		me.present(1.0 / 60.0)
	var ankles := GSHumanoidLegs.ankles(me.figure.skeleton()) if me.figure != null else []
	var floor_y := me.controller.state.position.y
	var low := INF
	var mid := Vector3.ZERO
	for at: Vector3 in ankles:
		low = minf(low, absf(at.y - floor_y))
		mid += at / maxf(ankles.size(), 1)
	var look := -me.camera.global_basis.z
	var off_centre := rad_to_deg(look.angle_to(mid - me.camera.global_position))
	_check(me.body_mesh.visible and me.figure != null and me.figure.first_person == GSHumanoidOwnView.LEGS,
		"looking 60 degrees down, the legs are drawn and the rest is not")
	_check(ankles.size() == 2 and off_centre < me.camera.fov * 0.5,
		"and the feet are in view (%.0f degrees off centre of a %.0f degree view)" % [off_centre, me.camera.fov])
	_check(low < 0.06, "the lower foot is on the floor under the eye (%.3f m off it)" % low)
	_check_own_hip_cap(me)
	_check_launcher_reload_hides_body(me, client)
	_check_rebuilt_own_body(me)
	_check_eye_killview_hides_killer(g, me, client)
	_check_eye_spectate_hides_watched(g, me, client)
	client.player = null
	client.game = null
	client.free()
	g.queue_free()
	_done()


## [b]Looking down never puts the cut waist in the middle of the screen.[/b] In LEGS mode gs-player-char closes
## the cut belly with a flat disc on the hips (`OwnHipCap`); seen from above it reads as a head (owner's match
##: "looking down shows own body: brown disk head and camo legs"). Swept over the pitch and the
## field-of-view setting's top half (100, the default, and 120, its top; horizontal at 4:3 as the setting is): the
## disc's rim is below the screen at any pitch, bar a sliver of 1.5% of its height (a full clearance at 60 down
## would put the feet out of view). Its centre alone passed while the near half filled the bottom of
## the screen as a brown dome from 30 to 55 degrees down (footage 5azh 12:08).
func _check_own_hip_cap(me: FcPlayer) -> void:
	var cap: Node3D = me.figure.find_child("OwnHipCap", true, false) if me.figure != null else null
	if not _check(cap != null and me.figure.first_person == GSHumanoidOwnView.LEGS, "legs mode closes the waist with gs-player-char's hip cap"):
		return
	var seen: PackedStringArray = []
	var swept := 0
	for fov: float in [100.0, 120.0]:
		me.set_field_of_view(fov)
		for pitch: float in [-20.0, -30.0, -40.0, -50.0, -60.0, -70.0, -80.0, -89.0]:
			me.view_now = Vector2(me.controller.state.yaw, pitch)
			for _i in 4:
				me.present_own_body(GSPlayerViewRules.BODY_LEGS)
				me.present(1.0 / 60.0)
			swept += 1
			var deepest := _rim_on_screen(me.camera, cap.get_child(0) as MeshInstance3D)
			if deepest < 0.97:
				seen.append("%d deg at fov %d: %.2f" % [int(pitch), int(fov), deepest])
	_check(swept == 16 and seen.is_empty(), "looking 20 to 89 degrees down, the hip cap is never inside the screen (fields of view 100 and 120)", ", ".join(seen))


## The highest the hip cap's rim reaches on screen, in half-screen heights below the centre (1 = the bottom edge, INF =
## all of it behind the camera or to the side).
func _rim_on_screen(camera: Camera3D, cap: MeshInstance3D) -> float:
	var out := INF
	if cap == null:
		return out
	# Godot's fov is vertical here.
	var half := tan(deg_to_rad(camera.fov * 0.5))
	var radius := (cap.mesh as CylinderMesh).top_radius
	var into := camera.global_transform.affine_inverse() * cap.global_transform
	for i in 16:
		var local := into * (Vector3(radius, 0.0, 0.0).rotated(Vector3.UP, TAU * i / 16.0))
		if local.z < 0.0 and absf(local.x / local.z) / half < 1.78:
			out = minf(out, absf(local.y / local.z) / half)
	return out


## A converted world's small props stop casting the sun shadow once gs-game has
## GSGameShadowRules (API 68); cover-sized ones keep it. Older gs-game trims nothing.
func _check_prop_shadow_trim() -> void:
	var rules := FcPropShadows.FcNewerApi.script_of(&"GSGameShadowRules")
	var old_min: Variant = rules.get(&"game_prop_min") if rules != null else null
	FcPropShadows.set_defaults()
	var level := Node3D.new()
	var props := Node3D.new()
	props.name = "Props"
	level.add_child(props)
	var cup := _box_prop(Vector3(0.2, 0.3, 0.2))
	var crate := _box_prop(Vector3(1.2, 1.0, 1.2))
	props.add_child(cup)
	props.add_child(crate)
	add_child(level)
	var cut := FcPropShadows.after_attach(level)
	var want_cut := 1 if FcPropShadows.active() else 0
	var cup_off := cup.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var crate_on := crate.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_check(cut == want_cut and cup_off == FcPropShadows.active() and crate_on,
		"a world's props under %.1f m stop casting the sun shadow (gs-game 68), crate-sized ones keep it" % FcPropShadows.PROP_SHADOW_MIN,
		"cut %d (want %d), cup off %s, crate on %s" % [cut, want_cut, cup_off, crate_on])
	level.queue_free()
	if rules != null:
		rules.set(&"game_prop_min", old_min)


func _box_prop(size: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	return mi


func _check_bot_flag() -> void:
	# The scoreboard header counts people and bots apart, so each row says which it is.
	var records := GSScoreboard.new()
	var _human := records.join("7", "Ada")
	var _bot := records.join("900000003", "Bot")
	var scores := GSMenuScoreboard.new()
	var feed := FcMenus.Board.new(scores, records)
	var snap := {}
	feed._rows_from_match(snap)
	var flags := {}
	for row: Dictionary in snap.get("players", []):
		flags[str(row["id"])] = row.get("bot")
	_check(flags.get("7") == false and flags.get("900000003") == true, "a scoreboard row says whether it is a bot", str(flags))
	# A second refresh refills the same row dictionaries in place, follows a score change, and drops a player who left.
	var kept: Dictionary = feed._row_cache["7"]
	var _chg := records.find("900000003")
	_chg.score = 5
	var again := {}
	feed._rows_from_match(again)
	var top: Dictionary = (again["players"] as Array)[0]
	_check(top["id"] == "900000003" and int(top["score"]) == 5 and int(top["rank"]) == 1, "a refresh follows a changed score and rank", str(top))
	_check(is_same(kept, feed._row_cache["7"]) and int(kept["rank"]) == 2, "rows are refilled in place, not rebuilt", str(kept))
	records.leave("7")
	var gone := {}
	feed._rows_from_match(gone)
	_check((gone["players"] as Array).size() == records.present_count() and feed._row_cache.size() == records.present_count(), "a player who left loses their row", str(feed._row_cache.size()))
	# The shared interactive board: right button, profile click on a player but not a bot, row menu.
	add_child(scores)
	# By path: gs-menu v0.1.43 lacks the probe, and naming its class there breaks the whole script. Without it the check below fails.
	var probe: Dictionary = {"why": "this gs-menu has no scoreboard probe"}
	if ResourceLoader.exists("res://addons/gs_menu/ui/gs_menu_scoreboard_probe.gd"):
		probe = await load("res://addons/gs_menu/ui/gs_menu_scoreboard_probe.gd").call(&"run", scores, get_tree())
	_check(bool(probe.get("ok", false)), "the board goes interactive, a click opens a player's profile and a right click gives a menu", str(probe))
	scores.free()
	records.free()


## [b]An eye-view kill view never draws the killer's live body at its lens[/b], not even on the frame the play
## starts and not when the replay cannot pose it (no stage here: the kill is not found). Footage 1217 #20.
func _check_eye_killview_hides_killer(g: FcGame, me: FcPlayer, client: FcClient) -> void:
	var added: GSResult = g.add_player(12, "Twelve")
	var killer: FcPlayer = added.value if added.ok else null
	if not _check(killer != null, "a killer to watch through"):
		return
	killer.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"twelve"))
	var rules := GSKillViewRules.new()
	rules.enabled = true
	rules.camera = GSKillViewRules.Camera.EYE
	var ring := GSKillViewRing.new(rules)
	for i in 120:
		var _r := ring.record(12, float(i) / 30.0, Transform3D(Basis(), killer.global_position + Vector3(0.0, 1.6, 0.0)), 80.0, Vector2(0.5, 0.5))
	var _n := ring.note_kill(12, 9, 3.0, {"killer": "Twelve", "weapon": "carbine"})
	var clips := ring.collect(4.0)
	var port := SubViewport.new()
	add_child(port)
	var view := GSKillViewClient.new()
	port.add_child(view)
	view.setup(rules)
	view.kv.auto_process = false
	client.killview = view
	client.player = null  # dead: a living player defers the view
	killer.body_mesh.visible = true
	client._on_killview(clips[0]["clip"] if not clips.is_empty() else {}, {"killer": "Twelve", "weapon": "carbine"})
	var first := view.is_active() and not killer.body_mesh.visible
	var during := true
	for _i in 4:
		view.kv.advance(0.25)
		client._spectator.replay_fade(client, 0.25)
		during = during and not killer.body_mesh.visible
	view.kv.killcam.skip()
	client._spectator.replay_fade(client, 1.0 / 60.0)
	_check(first and during and killer.body_mesh.visible,
		"an eye-view kill view hides the killer's live body from its first frame, and shows it after (first %s, during %s, after %s)"
			% [first, during, killer.body_mesh.visible])
	client.player = me
	client.killview = null
	port.queue_free()
	g.remove_player(12)


## [b]Dead and watching through somebody's eye (the freeze camera on your killer, first person on whoever is next),
## their live body is not drawn around the lens[/b], also on the frame the kill view hands back after re-showing the
## bodies, and it is drawn again once you respawn. Footage 1217 #6: bare arms and a scope filling the screen.
func _check_eye_spectate_hides_watched(g: FcGame, me: FcPlayer, client: FcClient) -> void:
	var added: GSResult = g.add_player(13, "Thirteen")
	var watched: FcPlayer = added.value if added.ok else null
	if not _check(watched != null and g.spectate != null and g.spectate.manager != null, "somebody to watch through"):
		return
	watched.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"thirteen"))
	watched.body_mesh.visible = true
	var key := str(me.player_id)
	me.health.alive = false
	me.health.health = 0.0
	g.spectate.death(key, me.global_position, "13")
	var seen: PackedStringArray = []
	for mode: int in [GSSpectatorView.Mode.FREEZE_CAM, GSSpectatorView.Mode.FIRST_PERSON]:
		var view := g.spectate.manager.view(key)
		view.mode = mode as GSSpectatorView.Mode
		view.target = "13"
		view.until_tick = -1
		client._spectator.frame(client)
		var framed := not watched.body_mesh.visible
		watched.body_mesh.visible = true  # the kill view's end restores every body it posed
		client._show_killview_killer()
		if not (framed and not watched.body_mesh.visible):
			seen.append("mode %d: framed %s, after the kill view %s" % [mode, framed, not watched.body_mesh.visible])
	me.health.alive = true
	me.health.health = me.health.max_health
	g.spectate.spawned(key)
	client._spectator.frame(client)
	_check(seen.is_empty() and watched.body_mesh.visible,
		"watching through somebody's eye hides their live body, and it is back once you respawn (back %s)" % watched.body_mesh.visible,
		", ".join(seen))
	_check_click_notice_retired(client)
	_check_tags_apart(g, client)
	g.remove_player(13)


## Two players behind one another do not stack their name tags: the nearer one's stays, `cl_nametag_declutter 0` draws both. A gs-ui
## without the sweep (before API 44) draws both as before.
func _check_tags_apart(g: FcGame, client: FcClient) -> void:
	var camera := Camera3D.new()
	add_child(camera)
	camera.global_position = Vector3(0.0, 50.0, 0.0)
	var tags: Array[GSHealthTag] = []
	for i in 2:
		var added: GSResult = g.add_player(14 + i, "Tag %d" % i)
		var body: FcPlayer = added.value
		var tag := GSHealthTag.new()
		body.add_child(tag)
		body._health_tag = tag
		tag.global_position = Vector3(0.1 * i, 50.0, -6.0 - 2.0 * i)
		tag.update(1.0, false, true, body.display_name, false, 0.016)
		tag.visible = true
		tags.append(tag)
	var swept := tags[0].has_method(&"declutter")  # an older gs-ui has none
	GSSimFcTagRules.sync(client)
	GSSimFcTagRules.sweep(client, camera)
	_check(not swept or (not tags[0].cluttered and tags[1].cluttered), "of two tags in one place the nearer is drawn and the other makes way")
	client.TagRules.declutter = false
	GSSimFcTagRules.sweep(client, camera)
	client.TagRules.declutter = true
	_check(not swept or not tags[1].cluttered, "and cl_nametag_declutter 0 draws them both")
	for i in 2:
		g.remove_player(14 + i)
	camera.queue_free()


## "Click to play" comes down once the mouse drives the view, however it got captured, and stays while it is free.
func _check_click_notice_retired(client: FcClient) -> void:
	var kept_hud := client.hud
	var kept_override: Variant = client.mouse_capture_override
	var hud := FcHud.new()
	add_child(hud)
	hud.build(null)  # in the tree it processes, and an unbuilt HUD has no widgets to draw
	client.hud = hud
	hud.notice("Click to play. Escape again for the menu.")
	client.mouse_capture_override = false
	client._spectator.frame(client)
	var free := hud.notice_label.text
	client.mouse_capture_override = true
	client._spectator.frame(client)
	_check(free.begins_with("Click to play") and hud.notice_label.text == "",
		"'Click to play' stays while the mouse is free and goes once it drives the view (free '%s', captured '%s')" % [free, hud.notice_label.text])
	client.hud = kept_hud
	client.mouse_capture_override = kept_override
	hud.queue_free()


## Your own body rebuilt after the frame's own-body pass (a team mode starting at a map vote: `follow_team_body`)
## comes back as first person drew it, never the whole figure around the eye (footage 1217 #19: giant stretched
## camo and a red-tinted polygon over the screen, frozen by the map load).
func _check_rebuilt_own_body(me: FcPlayer) -> void:
	var seen: PackedStringArray = []
	for mode: int in [GSPlayerViewRules.BODY_OFF, GSPlayerViewRules.BODY_LEGS]:
		me.present_own_body(mode)
		var old_figure := me.figure
		me.rebuild_body()
		var drawn := me.body_mesh != null and me.body_mesh.visible
		var view: int = me.figure.first_person if me.figure != null else -1
		var ok := me.figure != old_figure and (not drawn if mode == GSPlayerViewRules.BODY_OFF else drawn and view == GSHumanoidOwnView.LEGS)
		if not ok:
			seen.append("mode %d: drawn %s, view %d" % [mode, drawn, view])
	_check(seen.is_empty(), "a rebuilt own body is drawn as first person drew it, never whole around the eye", ", ".join(seen))


## Reloading the launcher hides your own body in first person: the tube swings down past the hip and the drawn legs and
## torso covered it (FC judge, launcher reload, #22266). Any other weapon's reload keeps the legs.
func _check_launcher_reload_hides_body(me: FcPlayer, client: FcClient) -> void:
	var given: GSResult = me.arsenal.give(AwWeaponIds.LAUNCHER)
	var slot: GSWeaponSlot = given.value if given.ok else null
	if slot != null:
		var _held := me.arsenal.equip(slot.def.slot)
		slot.magazine = 0
	var reloading := slot != null and me.arsenal.begin_reload(0)
	me.present_own_body(client.own_body_mode())
	var hidden := not me.body_mesh.visible
	me.arsenal.cancel_reload()
	me.present_own_body(client.own_body_mode())
	_check(reloading and hidden and me.body_mesh.visible,
		"reloading the launcher hides your own body, and it comes back after (reloading %s, hidden %s, back %s)"
		% [reloading, hidden, me.body_mesh.visible])
	# The shadow-only copy of your own body is for the lights: drawn by the eye it was a dark cut-out beside the gun (LMG judge).
	var own_bit := 1 << (me.OWN_SHADOW_LAYER - 1)
	_check(me.camera != null and me.camera.cull_mask & own_bit == 0,
		"the eye leaves out your own shadow copy's layer (cull mask %d)" % (me.camera.cull_mask if me.camera != null else -1))

