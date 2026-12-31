extends "headless_presentation_audio.gd"

## A dead body falls as the server said: the death rides the KILL, the client builds a ragdoll from
## the figure it draws, the body lies on the floor rather than through it.
func _test_bodies_fall() -> void:
	_section("A dead body falls the way the server picked, and gets up on respawn")

	var g := FcGame.new()
	g.is_authority = true
	add_child(g)
	var _set := g.setup(FcMap.dm_box())
	var dmg := GSDamage.new()
	dmg.attacker = 3
	dmg.weapon_id = AwWeaponIds.SNIPER
	dmg.amount = 120.0
	dmg.direction = Vector3(0, 0, -1)
	var plain := g.decide_death(9, dmg)
	_check(plain.reaction != &"power_launch", "by default a sniper kill does not launch (%s)" % plain.reaction)
	g.ragdoll_rules.set_cvar("sv_ragdoll_exaggerate", "1")
	var sniped := g.decide_death(9, dmg)
	_check(sniped.reaction == &"power_launch", "with sv_ragdoll_exaggerate a sniper kill is a power launch (%s)" % sniped.reaction)
	g.ragdoll_rules.set_cvar("sv_ragdoll_exaggerate", "0")
	dmg.weapon_id = AwWeaponIds.PISTOL
	var counted := {}
	for tick in range(200):
		g._tick = tick
		var d := g.decide_death(9, dmg)
		counted[d.reaction] = int(counted.get(d.reaction, 0)) + 1
	_check(not counted.has(&"power_launch") and not counted.has(&"headshot_launch") and counted.size() >= 2,
		"a pistol body shot never launches, and is not always the same fall (%s)" % str(counted))
	g.ragdoll_rules.set_cvar("sv_ragdoll_reactions", "limp=0,crumple=0,face_plant=1")
	_check(g.decide_death(9, dmg).reaction == &"face_plant", "sv_ragdoll_reactions reweights the server's pick")
	g.ragdoll_rules.set_cvar("sv_ragdoll_reactions", "")

	# The wire: the death rides KILL, and an older kill still reads.
	var wrote := FcEvents.write_kill(3, 9, "sniper", false, true, sniped)
	var read := FcEvents.read_kill(GSNetReader.new(wrote))
	var back := GSPlayerDeath.from_dict(read)
	_check(bool(read["ok"]) and bool(read["critical"]) and back.reaction == sniped.reaction
		and back.roll_seed == sniped.roll_seed and absf(back.damage - 120.0) < 0.5
		and back.direction.distance_to(sniped.direction) < 0.02,
		"the KILL carries the reaction, the seed, the damage and the direction (%d bytes)" % wrote.size())
	var old := FcEvents.read_kill(GSNetReader.new(FcEvents.write_kill(3, 9, "pistol", true, false)))
	_check(bool(old["ok"]) and not old.has("death_reaction") and GSPlayerDeath.from_dict(old).reaction == &"limp",
		"a KILL without one reads as a plain fall")

	# The client's half, on a floor in a physics world.
	var floor_body := _test_floor()
	var yard := GSPlayerRagdolls.new()
	add_child(yard)

	var player := FcPlayer.new()
	player.setup(FcPlayer.Mode.HEADLESS, FcMap.dm_box(), 6, "Faller")
	add_child(player)
	# Away from the origin: the game above keeps a collision copy of the level there.
	player.spawn(Transform3D(Basis(), Vector3(20.0, 0.0, 20.0)), 0)
	player.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"faller"))
	player.present(0.016)
	player.make_dead()
	var fall := GSPlayerDeath.new()
	fall.reaction = &"limp"
	fall.direction = Vector3(1, 0, 0)
	fall.damage = 80.0
	var gun_mesh := BoxMesh.new()
	var gun_node := MeshInstance3D.new()
	gun_node.mesh = gun_mesh
	player.held = AwWorldModel.new()
	player.held.add_child(gun_node)
	player.body_mesh.add_child(player.held)
	var body := _fall_own_corpse(player, yard, fall)
	var gun_in_ragdoll := false
	if body != null:
		for m in body.find_children("*", "MeshInstance3D", true, false):
			gun_in_ragdoll = gun_in_ragdoll or (m as MeshInstance3D).mesh == gun_mesh
	_check(not gun_in_ragdoll and not player.held.visible,
		"the held gun is not copied into the falling body (it would stay on end in the hand)")
	player.body_mesh.remove_child(player.held)
	player.held.free()
	player.held = null
	_check(body != null and body.style == GSPlayerRagdollRules.Style.RAGDOLL and body.part_count() == 11,
		"the stock avatar falls as an eleven-part ragdoll, the trunk bending at the waist (%s)" % (str(body.describe()) if body != null else "none"))
	_check(not player.body_mesh.visible, "and the standing figure is hidden")
	var waited := 0.0
	while waited < 8.0 and not body.settled:
		await get_tree().physics_frame
		waited += get_physics_process_delta_time()
	_check(body.settled and body.centre().y < 0.6 and body.lowest_point() > -0.12,
		"it lies on the floor and stops (torso %.2f m, lowest %.2f m, %.1f s)" % [body.centre().y, body.lowest_point(), waited])
	player.health.alive = true
	player.present(0.016)
	_check(player.body_mesh.visible, "a respawn draws the figure again")

	yard.rules.enabled = false
	player.make_dead()
	var toppled: GSPlayerRagdoll = player.fall_body(yard, fall)
	_check(toppled != null and toppled.style == GSPlayerRagdollRules.Style.TOPPLE, "sv_ragdoll 0: a topple, no physics")
	player.health.alive = true
	player.present(0.016)
	yard.rules.style = GSPlayerRagdollRules.Style.HIDE
	player.make_dead()
	_check(player.fall_body(yard, fall) == null and not player.body_mesh.visible,
		"sv_ragdoll_style hide: nothing, and the figure gone")

	var client := FcClient.new()
	client.game = g
	client._build_ragdolls()
	# The client is not in the tree here (its _ready builds a whole game); its yard has to be.
	client.remove_child(client.ragdolls)
	add_child(client.ragdolls)
	_test_severed_parts(g, client)
	var eleven: FcPlayer = g.add_player(11, "Eleven").value
	eleven.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"eleven"))
	eleven.make_dead()
	var entry := GSKillFeed.Entry.new()
	entry.victim_key = "11"
	entry.set_meta(&"death", fall)
	_test_bodies_fall_critical(g, floor_body, yard, player, client, entry, eleven)


## While you live your own figure is drawn cut (legs: no torso or head, a disc on the waist; body: no neck,
## head or shoulders); neither view is ever what falls. Returns the legs view's corpse.
func _fall_own_corpse(player: FcPlayer, yard: GSPlayerRagdolls, fall: GSPlayerDeath) -> GSPlayerRagdoll:
	var body: GSPlayerRagdoll = null
	for view: int in [FcPlayer.OWN_VIEW_BODY, FcPlayer.OWN_VIEW_LEGS]:
		if body != null:
			# Seen dead first, or the figure stays down for the next view.
			player.make_dead()
			player.present(0.016)
			player.health.alive = true
			player.present(0.016)
		player.figure.first_person = view
		var cut := _shrunk_bones(player)
		body = player.fall_body(yard, fall, false)
		var bones := 0
		var gone := PackedStringArray()
		var caps := 0
		if body != null:
			for skel: Skeleton3D in body.find_children("*", "Skeleton3D", true, false):
				for i in skel.get_bone_count():
					bones += 1
					if skel.get_bone_pose_scale(i).x < 0.99:
						gone.append(skel.get_bone_name(i))
			for m: MeshInstance3D in body.find_children("*", "MeshInstance3D", true, false):
				caps += 1 if m.mesh is CylinderMesh else 0
		_check(cut > 0 and bones > 0 and gone.is_empty() and caps == 0,
			"your own corpse is whole, not the first-person %s view (%d cut before, %d bones, shrunk %s, %d hip caps)" % ["legs" if view == FcPlayer.OWN_VIEW_LEGS else "body", cut, bones, str(gone), caps])
	return body


const SEVER_CHECKS := 9


## Only the part the killing hit landed on comes off, and only by a strong gun: the server's decision, over KILL, to the
## body a client draws, from several killers (the old pick was a shuffle seeded by the ids, so one killer proves nothing).
func _test_severed_parts(g: FcGame, client: FcClient) -> void:
	# Which part comes off is decided in gs-sim alone, so without the library there is nothing to check.
	if not GSSim.has(&"sever"):
		print("  SKIP: no GSSimSever here, so no body part comes off")
		_skipped += SEVER_CHECKS
		return
	var added: GSResult = g.add_player(21, "Severed")
	var victim: FcPlayer = added.value if added.ok else null
	if victim == null:
		_check(false, "a victim to sever")
		return
	victim.spawn(Transform3D(Basis(), Vector3(8.0, 0.0, 8.0)), 0)
	victim.attach_body_mesh(Color.WHITE, FcAvatars.stock_avatar(&"severed"))
	var sniper := AwWeaponIds.SNIPER
	var shotgun := AwWeaponIds.SHOTGUN
	var chest := Vector3(0.0, 1.2, 0.0)
	var arm_r := Vector3(0.28, 1.1, 0.0)
	var arm_l := Vector3(-0.28, 1.1, 0.0)
	var head := Vector3(0.0, 1.65, 0.0)
	# What it is, weapon, distance, pellets on the head, pellets on the right arm, the killing point, and the parts off.
	var cases: Array[Array] = [
		["a sniper headshot takes the head", sniper, 30.0, 0, 0, head, [&"head"]],
		["a sniper hit on the right arm takes that arm", sniper, 30.0, 0, 0, arm_r, [&"arm_r"]],
		["and on the left, the left", sniper, 30.0, 0, 0, arm_l, [&"arm_l"]],
		["a chest hit takes nothing", sniper, 30.0, 0, 0, chest, []],
		["a pistol headshot takes nothing", AwWeaponIds.PISTOL, 5.0, 0, 0, head, []],
		["nor an SMG's", AwWeaponIds.SMG, 5.0, 0, 0, head, []],
		["a close shotgun headshot with two stray pellets on an arm takes only the head", shotgun, 3.0, 7, 2, head, [&"head"]],
		["a shotgun's pellets split over two parts are not added up", shotgun, 3.0, 4, 4, head, []],
		["a shotgun headshot at 20 m takes nothing", shotgun, 20.0, 9, 0, head, []],
	]
	for one: Array in cases:
		var seen := PackedStringArray()
		var right := true
		for killer in range(1, 7):
			victim.health.alive = true
			victim.present(0.016)
			var shot: GSShot = null
			if int(one[3]) + int(one[4]) > 0:
				shot = GSShot.new()
				shot.attacker = killer
				var _r := shot.pellets.resize(9)
				for i in int(one[3]):
					shot.damages.append(_severing_hit(killer, victim, one[1], one[2], head))
				for i in int(one[4]):
					shot.damages.append(_severing_hit(killer, victim, one[1], one[2], arm_r))
			g._resolving_shot = shot
			var lethal := _severing_hit(killer, victim, one[1], one[2], one[5])
			var death := g.decide_death(21, lethal)
			g._resolving_shot = null
			var read := FcEvents.read_kill(GSNetReader.new(FcEvents.write_kill(killer, 21, String(one[1]), lethal.is_headshot(), lethal.critical, death)))
			var entry := GSKillFeed.Entry.new()
			entry.killer_key = str(killer)
			entry.victim_key = "21"
			entry.set_meta(&"death", GSPlayerDeath.from_dict(read))
			entry.set_meta(&"critical", bool(read["critical"]))
			victim.make_dead()
			client._on_solo_kill.call(entry)
			var off := _parts_off(victim)
			right = right and off == one[6]
			seen.append(str(off))
			client.ragdolls.clear()
			# Seen dead, or the next life starts on this one's stumps.
			victim.present(0.016)
		_check(right, "%s (%s)" % [one[0], ", ".join(seen)])
	g.remove_player(21)


static func _severing_hit(killer: int, victim: FcPlayer, weapon: StringName, distance: float, at: Vector3) -> GSDamage:
	var out := GSDamage.new()
	out.attacker = killer
	out.victim = 21
	out.weapon_id = weapon
	out.amount = 150.0
	out.distance = distance
	out.direction = Vector3(0, 0, -1)
	out.point = victim.controller.state.position + at
	out.hit_group = &"head" if at.y > 1.5 else &"chest"
	out.critical = at.y > 1.5
	return out


## The parts whose bones a break shrank to the stump, by the skeleton's own names and sides.
static func _parts_off(player: FcPlayer) -> Array:
	var names := {GSPlayerRagdoll.Role.HEAD: &"head", GSPlayerRagdoll.Role.ARM_L: &"arm_l", GSPlayerRagdoll.Role.ARM_R: &"arm_r",
		GSPlayerRagdoll.Role.LEG_L: &"leg_l", GSPlayerRagdoll.Role.LEG_R: &"leg_r"}
	var out: Array = []
	var skel: Skeleton3D = player.figure.skeleton()
	for i in skel.get_bone_count():
		var part: Variant = names.get(GSPlayerRagdoll.role_of_name(skel.get_bone_name(i)))
		if part != null and skel.get_bone_pose_scale(i).x < 0.01 and not out.has(part):
			out.append(part)
	return out


## A lethal critical, solo: the body comes apart before it falls, as a KILL message's does.
func _test_bodies_fall_critical(g: FcGame, floor_body: StaticBody3D, yard: GSPlayerRagdolls, player: FcPlayer, client: FcClient, entry: GSKillFeed.Entry, victim: FcPlayer) -> void:
	entry.set_meta(&"critical", true)
	var whole := _shrunk_bones(victim)
	_test_bodies_fall_rest(g, floor_body, yard, player, client, entry)
	_check(whole >= 0 and _shrunk_bones(victim) > whole,
		"solo, a lethal critical takes a limb off the victim, as the connected path does (%d to %d bones shrunk)" % [whole, _shrunk_bones(victim)])


func _test_bodies_fall_rest(g: FcGame, floor_body: StaticBody3D, yard: GSPlayerRagdolls, player: FcPlayer, client: FcClient, entry: GSKillFeed.Entry) -> void:
	client._on_solo_kill.call(entry)
	_check(client.ragdolls.live().size() == 1, "solo, a kill's entry carries the fall and the client draws it")
	_check(client.ragdolls.rules == g.ragdoll_rules, "and it draws under the game's (the server's) rules")

	# Connected, the KILL often lands before the snapshot that says the victim is dead: the stale
	# alive flag must not stand the figure up again to play a second, standing death.
	yard.rules.style = GSPlayerRagdollRules.Style.RAGDOLL
	yard.rules.enabled = true
	player.health.alive = true
	player.present(0.016)
	var before := yard.live().size()
	var early: GSPlayerRagdoll = player.fall_body(yard, GSPlayerDeath.new())
	player.present(0.016)
	_check(early != null and not player.body_mesh.visible,
		"a fall while the mirror still reads alive keeps the standing figure hidden")
	_check(player.fall_body(yard, GSPlayerDeath.new()) == null and yard.live().size() == before + 1,
		"a second fall of the same body builds no second ragdoll (%d live)" % (yard.live().size() - before))
	player.make_dead()
	player.present(0.016)
	player.health.alive = true
	player.present(0.016)
	_check(player.body_mesh.visible, "once seen dead, the respawn draws the figure again")
	var _late: GSPlayerRagdoll = player.fall_body(yard, GSPlayerDeath.new())
	player.set(&"_down_at_ms", Time.get_ticks_msec() - 5000)
	player.present(0.016)
	_check(player.body_mesh.visible, "and if the dead snapshot never came, it gets up after a grace")

	client.ragdolls.queue_free()
	client.free()
	yard.queue_free()
	player.queue_free()
	floor_body.queue_free()
	g.queue_free()
	_done()


## A kill that lands after the podium is up (24 on the banner, 25 on the board) is on the podium too.
func _check_late_kill_on_podium(client: FcClient) -> void:
	# Held first: the people check plays a wave on the winner, which replaces the looped cheer.
	if client.winner_reveal != null and client.winner_reveal.is_active():
		_check_podium_held(client)
	_check_podium_people(client)
	if client.winner_reveal == null or not client.winner_reveal.is_active():
		return
	var board: GSScoreboard = client.game.match_node.scoreboard
	var late: GSPlayerScore = board.ranked()[0]
	late.kills += 7
	board.score_changed.emit(late)
	_check(client.winner_reveal.subtitle_label.text.begins_with("%d " % late.kills),
		"a kill replicated after the podium is up updates the banner", client.winner_reveal.subtitle_label.text)


## Footage 25:17: the podium people stood in an A-pose (the one-shot cheer ended before they faded in) and your gun stayed on screen.
func _check_podium_held(client: FcClient) -> void:
	var standing := client.winner_reveal.figure_of(0) as GSHumanoidFigure
	if standing != null:
		for _i in 8:
			standing.animate(0.0, 0.5)
	_check(standing != null and standing.action == &"cheer", "the winner is still cheering once the podium has faded in",
		str(standing.action) if standing != null else "no figure")
	var mine := client.player
	var hands: Node3D = mine.weapons.view_model() if mine != null and mine.weapons != null else null
	if hands != null:
		mine._present_view_model(mine.controller.state)
	_check(hands != null and not hands.visible, "your own gun stays off the podium after the per-frame view runs",
		"alive %s" % (mine.is_alive() if mine != null else false))


## The video review: the podium showed cartoon heads. Each place now stands the player's person as the
## match drew them (gs-ui 32's figure), and an emote key pressed by a player on the podium plays on that person.
func _check_podium_people(client: FcClient) -> void:
	if client.winner_reveal == null or not client.winner_reveal.is_active():
		_check(false, "the podium stands each player's person, and an emote plays on the one standing there", "no podium")
		return
	var standing: Node3D = client.winner_reveal.figure_of(0)
	var built := standing is GSHumanoidFigure and (standing as GSHumanoidFigure).skeleton() != null
	var emoted := client.winner_reveal.emote(0, &"wave")
	var place: int = client._podium_ids.find(client.player.player_id) if client.player != null else -1
	var mine: Object = client._avatar_figure(0)
	_check(built and emoted and client._podium_ids.size() == mini(client.game.match_node.scoreboard.ranked().size(), 3)
		and (place < 0 or mine == client.winner_reveal.figure_of(place)) and (place >= 0 or client.player == null or mine == client.player.figure),
		"the podium stands each player's person, and an emote plays on the one standing there",
		"built %s, emoted %s, ids %s, local place %d" % [built, emoted, client._podium_ids, place])


## The family's rule since the first play test: M opens the maps and the modes, and solo a choice
## changes now. A whole offline client, because the change rebuilds its level.
func _test_the_map_menu() -> void:
	_section("M opens the maps and the modes, and solo a choice changes the map")
	var client := FcClient.new()
	client.force_offline = true
	add_child(client)
	for _i in 6:
		await get_tree().process_frame
	var menu: GSMenu = client.game_menu
	var keys: GSMenuBindings = menu.bindings if menu != null else null
	_check(keys != null and keys.key_for(GSMenuBindings.MAPS_ACTION) == "M" and keys.defaults_on("M").size() == 1,
		"the map menu is on M, and nothing else in the table is",
		str(keys.defaults_on("M").map(func(r: Dictionary) -> String: return str(r["label"]))) if keys != null else "no menu")
	var rows := client.map_menu_rows()
	_check(rows.filter(func(r: Dictionary) -> bool: return str(r["id"]).begins_with("map:")).size() > 1
		and rows.any(func(r: Dictionary) -> bool: return str(r["id"]).begins_with("mode:")),
		"it lists more than one map, and the modes this map can host", str(rows.map(func(r: Dictionary) -> String: return str(r["id"]))))
	menu.close_all()
	_check(menu.handle_event(_key_press(KEY_M)) and menu.picker.is_open(), "M opens the picker")
	var tabbed: bool = menu.maps.has_tabs() and keys.key_for(GSMenuBindings.MODES_ACTION) == "Minus"
	var _tab1 := menu.handle_event(_key_press(KEY_MINUS))
	var on_modes: bool = menu.picker.items.size() > 0 and menu.picker.items.all(func(r: Dictionary) -> bool: return str(r["id"]).begins_with("mode:"))
	var _tab2 := menu.handle_event(_key_press(KEY_MINUS))
	_check(tabbed and on_modes and menu.picker.items.all(func(r: Dictionary) -> bool: return str(r["id"]).begins_with("map:")),
		"the picker has a Maps and a Game modes tab, switched by - (rebindable), maps first")
	var wanted := &""
	var key := KEY_NONE
	for row in range(1, GSMenuPicker.PAGE_SIZE + 1):
		var it: Variant = menu.picker.at_row(row)
		if it is Dictionary and str((it as Dictionary)["id"]).begins_with("map:") and not bool((it as Dictionary)["current"]):
			wanted = StringName(str((it as Dictionary)["id"]).substr(4))
			key = KEY_0 + row
			break
	var _k := menu.handle_event(_key_press(key))
	for _i in 4:
		await get_tree().physics_frame
	_check(wanted != &"" and client.game.map.id == wanted and client._level != null and is_instance_valid(client._level),
		"choosing a map changes to it now, and the level is rebuilt", "%s, now %s" % [wanted, client.game.map.id])
	var mode_id := &""
	for r: Dictionary in client.map_menu_rows():
		if str(r["id"]).begins_with("mode:") and not bool(r["current"]):
			mode_id = StringName(str(r["id"]).substr(5))
			break
	var changed := await client.change_from_menu(StringName("mode:%s" % mode_id))
	_check(changed.ok and client.game.mode.id == mode_id and client.game.map.id == wanted,
		"and a mode changes on the same map", "%s: %s" % [mode_id, changed.error.message if not changed.ok else "ok"])
	# The Tab board draws gs-match's records, not the roster: the client builds it before the match node is in the tree.
	var present := client.game.match_node.scoreboard.present_count()
	menu.close_all()
	menu.scoreboard.open()
	_check(present >= 1 and menu.scoreboard.rows().size() == present and menu.scoreboard.rows().all(func(r: Dictionary) -> bool: return r.has("kills")),
		"the Tab board lists every record with its kills", "%d rows, %d present" % [menu.scoreboard.rows().size(), present])
	menu.scoreboard.close()
	# The summary board comes up with nobody holding Tab, so the next match closes it.
	client._on_match({"state": GSMatch.State.MATCH_END, "round": 1, "remaining_ticks": 0})
	var revealed: bool = client.winner_reveal != null and client.winner_reveal.is_active()
	_check_late_kill_on_podium(client)
	if client.killcam != null:
		client.killcam.skip()
	if client.winner_reveal != null:
		client.winner_reveal.skip()
	_check(revealed and menu.scoreboard.is_open(), "the end of the match reveals the winner, then raises the board by itself")
	_check_podium_portraits(client)
	# A parse error in the client script (a misplaced line in one function) leaves no killcam, podium or board at all.
	var script := load("res://game/fc_client.gd") as GDScript
	_check(script != null and script.can_instantiate(), "the client script parses, so the end-of-match flow exists at all")
	_check(client.winner_reveal != null and client.killcam != null, "the killcam is built at start and the podium by the first match end")
	client._on_match({"state": GSMatch.State.WARMUP, "round": 2, "remaining_ticks": 0})
	_check(not menu.scoreboard.is_open(), "and the next match takes it down again")
	# Overlapping screens that each restore "what they found" left the HUD hidden for good.
	client.hud.visible = false
	client._spectator.restore_hud(client)
	_check(client.hud.visible, "a HUD left hidden with no killview, killcam or reveal up comes back")
	client.hud.visible = false
	client._reveal_hid[client.hud] = true
	client._spectator.restore_hud(client)
	_check(not client.hud.visible, "and a HUD hidden by a screen that is up stays hidden")
	client._reveal_hid.clear()
	client.hud.visible = true
	remove_child(client)
	await _check_map_menu_tail(client)


func _check_map_menu_tail(client: FcClient) -> void:
	client.free()
	await get_tree().process_frame
	_done()


func _test_floor() -> StaticBody3D:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60, 1, 60)
	shape.shape = box
	shape.position = Vector3(0, -0.5, 0)
	floor_body.add_child(shape)
	add_child(floor_body)
	return floor_body


func _key_press(key: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = key
	e.keycode = key
	e.pressed = true
	return e


## By default a confirmed hit flashes the marker and raises no HP counter.
func _check_hit_without_hp_counter(client, hud, at: Vector3) -> void:
	client._on_hit(FcEvents.read_hit(GSNetReader.new(FcEvents.write_hit(7, 5.0, at, false, false))))
	_check(hud.hit_marker.alpha() > 0.9 and hud.damage_numbers.entries.is_empty(),
		"by default a hit flashes the marker and raises no HP counter")
	hud.hit_marker.advance(1.0)


func _test_feedback_from_the_wire() -> void:
	_section("The server's hits and medals become a hit marker, numbers, medals and points")
	var M := FcAwards.Medal

	var g := FcGame.new()
	g.is_authority = true
	g.headless = true
	g.register_service = false
	add_child(g)
	var _set := g.setup(FcMap.dm_box())
	var me: FcPlayer = g.add_player(6, "Broken").value
	var them: FcPlayer = g.add_player(7, "Victim").value

	var hud := FcHud.new()
	hud.config = GSUiConfig.new()
	add_child(hud)
	hud.build(null)
	hud.follow(me)

	var client := FcClient.new()
	client.game = g
	client.player = me
	client.hud = hud

	var at := them.global_position + Vector3(0.0, 1.4, 0.0)
	_check_hit_without_hp_counter(client, hud, at)
	hud.hit_numbers_enabled = true
	client._on_hit(FcEvents.read_hit(GSNetReader.new(FcEvents.write_hit(7, 34.0, at, false, false))))
	_check(hud.hit_marker.alpha() > 0.9 and not hud.hit_marker.kill, "a HIT flashes the hit marker, white")
	_check(hud.damage_numbers.entries.size() == 1 and int(hud.damage_numbers.entries[0]["amount"]) == 34,
		"and a number rises from where it landed, saying what it took")
	client._on_hit(FcEvents.read_hit(GSNetReader.new(FcEvents.write_hit(7, 20.0, at, false, false))))
	_check(hud.damage_numbers.entries.size() == 1 and int(hud.damage_numbers.entries[0]["amount"]) == 54,
		"a second hit on them straight after adds into the same number (%s)" % [hud.damage_numbers.entries.map(func(e: Dictionary) -> int: return int(e["amount"]))])
	client._on_hit(FcEvents.read_hit(GSNetReader.new(FcEvents.write_hit(7, 80.0, at, true, true))))
	_check(hud.hit_marker.kill and bool(hud.damage_numbers.entries[0]["headshot"]),
		"a lethal hit to the head turns the marker red and the number gold")
	hud.hit_marker.advance(1.0)
	hud.damage_numbers.advance(1.0)
	_check(hud.hit_marker.alpha() == 0.0 and hud.damage_numbers.entries.is_empty(), "and both are gone within a second")

	var award := FcEvents.read_award(GSNetReader.new(
		FcEvents.write_award(6, 7, FcAwards.points_for([M.FIRST_BLOOD, M.HEADSHOT]), 4, [M.FIRST_BLOOD, M.HEADSHOT])
	))
	client._on_award(award)
	var texts: Array = []
	for entry in hud._popups:
		for label in (entry[0] as Control).get_children():
			texts.append((label as Label).text)
	_check(texts == ["+175", "Victim"], "an AWARD for your kill puts \"+points  Victim\" by the crosshair (%s)" % [texts])
	_check(hud.medal_row.shown.size() == 2 and float(hud.medal_row.shown[1]["age"]) < 0.0,
		"and its medals, the second waiting its turn")
	hud.medal_row.advance(0.3)
	_check(hud.medal_row.labels() == PackedStringArray(["First Blood", "Headshot"]) and float(hud.medal_row.shown[1]["age"]) > 0.0,
		"then both, by name, in the order the server sent them")
	hud.present_body()
	_check(hud.vitals.streak == 4, "the streak row takes the server's streak (%d)" % hud.vitals.streak)
	hud.medal_row.advance(3.5)
	_check(hud.medal_row.shown.is_empty(), "and the medals fade out after a couple of seconds")

	client._on_award({"killer_id": 7, "victim_id": 6, "medals": [M.HEADSHOT], "points": 125, "streak": 1})
	hud.medal_row.advance(0.3)
	_check(hud.medal_row.shown.is_empty() and hud._popups.size() == 1, "somebody else's medals are not drawn on your screen")

	var catalogue := FcPresentation.sound_catalogue()
	var recipes := FcPresentation.sound_recipes()
	var unheard: Array = []
	for medal in FcAwards.MEDALS:
		var id := FcAwards.medal_sound(int(medal))
		if catalogue.find(id) == null or not recipes.has(id):
			unheard.append(String(id))
	_check(unheard.is_empty() and catalogue.find(FcPresentation.KILL_CONFIRMED) != null,
		"every medal and the kill confirmation is a sound with a stand-in (%s)" % [unheard])

	client.free()
	hud.queue_free()
	g.queue_free()
	_done()


func _test_blind_and_beacon() -> void:
	_section("An admin's beacon is drawn and heard, and a blind darkens one screen")

	var p := _make()
	var sink := p.audio.sink as GSAudioSinkNull

	var def := p.audio.catalogue.find(FcPresentation.BEACON_SOUND)
	_check(
		def != null and def.kind == GSAudioDef.Kind.POSITIONAL_3D and def.max_distance >= 90.0,
		"the ping is positional and carries at least as far as a shot",
		"a beacon's job is to say where somebody is"
	)
	sink.forget()
	_check(p.on_beacon(Vector3(4.0, 0.0, 2.0)) != 0 and sink.count_of(FcPresentation.BEACON_SOUND) == 1,
		"and it plays where the beacon is")

	var player := FcPlayer.new()
	player.setup(FcPlayer.Mode.HEADLESS, FcMap.dm_box(), 5, "Marked")
	add_child(player)
	player.spawn(Transform3D(Basis(), Vector3(0.0, 0.05, 18.0)), 0)

	var pings: Array[Vector3] = []
	player.beacon_pulsed.connect(func(at: Vector3) -> void: pings.append(at))

	player.present(0.016)
	_check(player.beacon_marker == null and pings.is_empty(), "no beacon, no marker and no ping")

	player.beacon = true
	player.present(0.016)
	_check(
		player.beacon_marker != null and pings.size() == 1,
		"switched on, it is drawn and pings at once rather than a second later"
	)
	for _i in range(30):
		player.present(0.016)
	_check(pings.size() == 1, "and not again inside the same second (%d pings)" % pings.size())
	for _i in range(40):
		player.present(0.016)
	_check(pings.size() == 2, "then once a second (%d pings in 1.1 s)" % pings.size())
	_check(
		pings[1].distance_to(player.controller.state.position) < 0.01,
		"from where the player is"
	)

	player.make_dead()
	player.present(0.016)
	_check(player.beacon_marker == null, "a dead player's beacon is not drawn over the corpse")

	player.health.alive = true
	player.beacon = false
	player.present(0.016)
	_check(player.beacon_marker == null, "and switched off, the marker goes")

	var hud := FcHud.new()
	hud.config = GSUiConfig.new()
	add_child(hud)
	hud.build(null)
	hud.follow(player)

	_check(
		hud.blind_overlay != null and hud.blind_overlay.get_index() == 0
			and not hud.blind_overlay.visible,
		"the blind is under every HUD widget, and off"
	)
	player.blinded = true
	hud.present_blind(FcHud.BLIND_FADE_SEC * 0.5)
	_check(
		hud.blind_overlay.visible and hud.blind_overlay.modulate.a > 0.4
			and hud.blind_overlay.modulate.a < 0.6,
		"blinded, it fades in rather than cutting (%.2f half way)" % hud.blind_overlay.modulate.a
	)
	hud.present_blind(1.0)
	# The whole viewport, not the HUD's rect: `GSHud` insets itself by the safe area and the first rendered
	# blind left a frame of the world round the edge. This is the one layout check a 64 x 64 headless
	# viewport can still answer, because the inset is the same sixteen pixels there.
	_check(
		hud.blind_overlay.get_global_rect().is_equal_approx(hud.get_viewport_rect()),
		"and covers the whole screen, not the safe area the HUD sits in",
		"%s against %s" % [hud.blind_overlay.get_global_rect(), hud.get_viewport_rect()]
	)
	player.blinded = false
	hud.present_blind(1.0)
	_check(not hud.blind_overlay.visible, "and lifted, it is gone")

	hud.queue_free()
	player.queue_free()
	p.queue_free()
	_done()


func _check_podium_portraits(client: FcClient) -> void:
	# The footage's podium was bare blocks: each place carries its player's head from the HUD's portrait cache.
	var ranked: Array = client.game.match_node.scoreboard.ranked()
	var face := ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGBA8))
	var match_text := load("res://game/fc_match_text.gd") as GDScript
	var pictured: Array = match_text.reveal_entries(ranked, func(_row: GSPlayerScore) -> Texture2D: return face)
	var bare: Array = match_text.reveal_entries(ranked)
	# The podium is set once, so its three faces render that frame past the one-a-frame budget (a held-back face stayed the old avatar).
	var cache: Object = client.hud.portrait_cache
	var spent := cache != null and bool(cache.call(&"may_build", -7)) and not bool(cache.call(&"may_build", -7)) \
		and bool(cache.call(&"may_build", -7, true))
	_check(not ranked.is_empty() and (pictured[0] as Dictionary).get("avatar") == face and not (bare[0] as Dictionary).has("avatar")
		and client.hud.has_method(&"portrait_of") and spent,
		"each podium place carries the player's portrait, rendered at once past the budget, and none without a source", "%d ranked" % ranked.size())
