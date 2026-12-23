extends "fc_server_suite.gd"

const FcNetBridge := preload("../game/fc_net_bridge.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcTestPorts := preload("test_ports.gd")

## An administrator's live tools, on a real dedicated server, typed the way a person types
## them.
##
## [codeblock]
## godot --headless --path . res://examples/headless_admin.tscn
## [/codeblock]
##
## A real [GSServer] listening on a port, [FcModule] loaded into it by path, three
## sessions adopted the way gs-server documents for a test — an administrator, a
## moderator and a player — and every command sent through [method GSConsole.execute]
## with a CHAT context built from the speaker's own session, which is exactly what
## `!noclip` in the chat box becomes. So the permission flag, the chat gate, the target
## resolution, the immunity rule, the audit line and the game's own handler all run, and
## what is asserted is the WORLD afterwards: a body below the floor and outside the wall,
## a hit that took nothing, a frozen player who did not move, a corpse.
##
## [b]Why the world and not the reply.[/b] Every one of these could reply "Ada had noclip
## turned on." while doing nothing — a modifier registered on one machine and not the
## other, a flag on the wrong object, a handler reaching a player who has since been
## rebuilt. The family's own lesson is that a value produced correctly and consumed by
## nothing looks exactly like a value produced wrongly, and only the consumer can tell.
##
## Whether the owning client PREDICTS a forced noclip rather than rubber-banding against it
## is `headless_net`'s, which is where a client exists.

var PORT := FcTestPorts.free_port()
const SERVER_DIR := "user://fc_admin"
const TICK_RATE := 64

const SECTIONS := 11
const CHECKS := 54



var _admin: GSClientSession = null
var _moderator: GSClientSession = null
var _player: GSClientSession = null



func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact — an administrator's live tools on a dedicated server")

	GSPaths.remove_tree(SERVER_DIR)

	if await _build():
		await _test_who_may()
		await _test_noclip()
		await _test_god()
		await _test_freeze()
		await _test_slap_and_slay()
		await _test_respawn_clears()
		await _test_kill_command()
		await _test_immunity_and_self()
		await _test_blind_and_beacon()
		await _test_return_after_a_map_change()
		await _test_reporting()

	_teardown()
	GSPaths.remove_tree(SERVER_DIR)

	_report_sections(_entered, _completed, SECTIONS, CHECKS)


# --- Bring-up ----------------------------------------------------------------

func _build() -> bool:
	if not await _boot_server("arena admin", PORT, SERVER_DIR, TICK_RATE):
		return false

	# The flags an operator's groups.yml hands out: the admin group has cheats, slay and
	# teleport; the moderator group has slay and teleport and NOT cheats.
	_admin = _adopt(4001, 71, "Boss", ["generic", "cheats", "slay", "teleport"], 60)
	_moderator = _adopt(4002, 72, "Mod", ["generic", "kick", "mute", "slay", "teleport"], 20)
	_player = _adopt(4003, 73, "Ada", [], 0)

	_step(8)
	return _game.player_for(73) != null and _game.player_for(71) != null


## Runs [param ticks] server ticks with Ada holding [param move].
func _step(ticks: int, move: GSFpsCommand = null) -> void:
	var command := move if move != null else GSFpsCommand.new()
	var behaviour := _module.bridge.behaviour_for(73)

	for _i in range(ticks):
		if behaviour != null:
			behaviour.last_move = command
		_tick += 1
		_module.bridge.server_tick(_tick)


func _move(forward: float, buttons: int = 0, yaw: float = 0.0) -> GSFpsCommand:
	var command := GSFpsCommand.new()
	command.move = Vector2(0.0, forward)
	command.yaw = yaw
	command.buttons = buttons
	return command


func _ada() -> FcPlayer:
	return _game.player_for(73)


## On open floor six metres short of the south wall — a spawn point, so nothing is in it.
##
## Not the origin: `dm_box` has its two-tier platform there, and a body teleported inside
## a box is pushed out of it over the next few ticks by the motor's depenetration, which
## reads exactly like a frozen player drifting. That is how this suite first failed.
func _put_ada_on_the_floor() -> void:
	_ada().controller.teleport(Vector3(0.0, 0.05, 18.0), 180.0, 0.0)
	_step(16)


# --- Sections ------------------------------------------------------------------

func _test_who_may() -> void:
	_section("who may")

	var refused := await _say(_player, "!noclip")
	_check(
		" ".join(refused).contains("permission")
		and not GSFpsAdminModifiers.is_noclipped(_ada().controller),
		"a player with no flags is refused, and stays on the ground",
		" / ".join(refused)
	)

	var moderated := await _say(_moderator, "!noclip Ada")
	_check(
		" ".join(moderated).contains("permission")
		and not GSFpsAdminModifiers.is_noclipped(_ada().controller),
		"a moderator cannot noclip anybody: that is cheats, and the group does not have it",
		" / ".join(moderated)
	)

	var frozen := await _say(_moderator, "!freeze Ada")
	_check(
		GSFpsAdminModifiers.is_frozen(_ada().controller),
		"but may freeze a griefer, which is slay", " / ".join(frozen)
	)

	var _unfrozen := await _say(_moderator, "!unfreeze Ada")
	_check(not GSFpsAdminModifiers.is_frozen(_ada().controller), "and let them go again")
	_done()


func _test_noclip() -> void:
	_section("noclip")

	_put_ada_on_the_floor()
	var standing := _ada().controller.state.position

	# The negative control first: the same three seconds of running, with no noclip, must
	# stop at the wall. Otherwise "outside the wall" below proves nothing about noclip.
	_step(TICK_RATE * 3, _move(1.0, 0, 180.0))
	var walled := _ada().controller.state.position
	_check(
		absf(walled.z) < _game.map.extent + 0.5 and absf(walled.x) < _game.map.extent + 0.5,
		"without noclip, three seconds of running ends at the wall",
		"at %s" % str(walled)
	)

	_put_ada_on_the_floor()
	var replies := await _say(_admin, "!noclip Ada")
	_check(
		GSFpsAdminModifiers.is_noclipped(_ada().controller),
		"an admin's !noclip Ada puts her in noclip", " / ".join(replies)
	)

	_step(TICK_RATE * 3, _move(1.0, 0, 180.0))
	var through := _ada().controller.state.position
	_check(
		absf(through.z) > _game.map.extent + 2.0 or absf(through.x) > _game.map.extent + 2.0,
		"and the same run goes straight through the wall",
		"at %s, the wall is at %.0f" % [str(through), _game.map.extent]
	)

	_ada().controller.teleport(standing)
	_step(TICK_RATE, _move(0.0, GSFpsCommand.BUTTON_CROUCH))
	_check(
		_ada().controller.state.position.y < -1.5,
		"and down through the floor", "y %.2f" % _ada().controller.state.position.y
	)

	_step(TICK_RATE * 2, _move(0.0, GSFpsCommand.BUTTON_JUMP))
	_check(
		_ada().controller.state.position.y > 3.0,
		"and up into the air, where she stays", "y %.2f" % _ada().controller.state.position.y
	)

	var _off := await _say(_admin, "!noclip Ada off")
	_step(2)
	_check(
		_ada().controller.state.mode != GSFpsState.Mode.NOCLIP,
		"!noclip Ada off lands her"
	)
	_done()


func _test_god() -> void:
	_section("god")

	_put_ada_on_the_floor()
	var _on := await _say(_admin, "!god Ada")
	var before := _ada().health.health
	var hit := GSDamage.make(71, 73, 50.0, _game.combat.damage_type(&""))
	hit.tick = _game.current_tick()
	_game.combat.apply_damage(hit)

	_check(
		hit.refused and is_equal_approx(_ada().health.health, before),
		"a godded player takes a 50-point hit and loses nothing",
		"%.0f -> %.0f" % [before, _ada().health.health]
	)

	var _off := await _say(_admin, "!god Ada off")
	var landed := GSDamage.make(71, 73, 30.0, _game.combat.damage_type(&""))
	landed.tick = _game.current_tick()
	_game.combat.apply_damage(landed)
	_check(
		_ada().health.health < before,
		"and !god Ada off makes the next one land",
		"%.0f" % _ada().health.health
	)

	var _buddha := await _say(_admin, "!buddha Ada")
	var fatal := GSDamage.make(71, 73, 5000.0, _game.combat.damage_type(&""))
	fatal.tick = _game.current_tick()
	_game.combat.apply_damage(fatal)
	_check(
		_ada().is_alive() and _ada().health.health >= 1.0,
		"buddha takes a fatal hit and leaves her standing on one",
		"%.1f" % _ada().health.health
	)
	var _no_buddha := await _say(_admin, "!buddha Ada off")
	var _hp := await _say(_admin, "!hp Ada 100")
	_check(is_equal_approx(_ada().health.health, 100.0), "and !hp Ada 100 heals her")
	_done()


func _test_freeze() -> void:
	_section("freeze")

	_put_ada_on_the_floor()
	var _on := await _say(_admin, "!freeze Ada")
	var at := _ada().controller.state.position

	_step(TICK_RATE * 2, _move(1.0, GSFpsCommand.BUTTON_JUMP))
	var moved := _ada().controller.state.position.distance_to(at)
	_check(moved < 0.05, "a frozen player holding forward and jump does not move",
		"%.3f m" % moved)
	_check(_ada().arsenal.disabled, "and cannot shoot either")

	var _off := await _say(_admin, "!unfreeze Ada")
	_step(TICK_RATE, _move(1.0))
	_check(
		_ada().controller.state.position.distance_to(at) > 1.0,
		"and !unfreeze lets her run again"
	)

	var _fast := await _say(_admin, "!speed Ada 2")
	_check(
		is_equal_approx(GSFpsAdminModifiers.speed_of(_ada().controller), 2.0),
		"!speed Ada 2 is a modifier the client will predict"
	)
	var _normal := await _say(_admin, "!speed Ada 1")
	_done()


func _test_slap_and_slay() -> void:
	_section("slap and slay")

	_put_ada_on_the_floor()
	var before := _ada().health.health
	var _slap := await _say(_admin, "!slap Ada 10")
	_check(
		is_equal_approx(_ada().health.health, before - 10.0)
		and _ada().controller.state.velocity.y > 1.0,
		"!slap Ada 10 costs ten health and throws her in the air",
		"%.0f health, %.1f m/s up" % [_ada().health.health, _ada().controller.state.velocity.y]
	)

	var _god := await _say(_admin, "!god Ada")
	var deaths := _deaths_of(73)
	var slain := await _say(_admin, "!slay Ada")
	_check(not _ada().is_alive(), "!slay Ada kills her, god mode or not", " / ".join(slain))
	_check(
		_deaths_of(73) == deaths + 1,
		"and the match counts it, because it is ordinary damage through gs-combat"
	)

	var again := await _say(_admin, "!slay Ada")
	_check(" ".join(again).contains("already dead"), "a second slay says she is already dead",
		" / ".join(again))
	_done()


func _test_respawn_clears() -> void:
	_section("a respawn is a new body")

	var _frozen := await _say(_admin, "!freeze Ada")
	var _noclip := await _say(_admin, "!noclip Ada")
	var brought := await _say(_admin, "!respawn Ada")
	_check(_ada().is_alive(), "!respawn Ada brings her back", " / ".join(brought))
	_check(
		not GSFpsAdminModifiers.is_frozen(_ada().controller)
		and not GSFpsAdminModifiers.is_noclipped(_ada().controller),
		"without the freeze or the noclip she died with"
	)
	_check(
		_ada().health.invulnerable
		and _module.services.mod_tools.is_active(&"73", GSModTools.ACTION_GOD),
		"but still godded, because god outlives a death on purpose"
	)
	var _off := await _say(_admin, "!god Ada off")
	_done()


## `kill`: open to every player (no permission flag), authoritative, and only ever the
## caller's own body. A death and a suicide on the scoreboard, then the ordinary respawn.
func _test_kill_command() -> void:
	_section("kill (a player's own suicide)")

	_check(_ada().is_alive(), "Ada starts the section alive")
	var deaths := _deaths_of(73)
	var suicides := _suicides_of(73)
	var boss_deaths := _deaths_of(71)

	var said := await _say(_player, "!kill")
	_check(not _ada().is_alive(), "!kill from a player with no flags kills her", " / ".join(said))
	_check(_deaths_of(73) == deaths + 1, "and the match counts the death")
	# A suicide is only scored in a live round; in a warm-up the death still counts.
	if _game.match_node.is_scoring():
		_check(_suicides_of(73) == suicides + 1, "as a suicide")
	else:
		_check(_suicides_of(73) == suicides, "outside a live round it is a death and no suicide point")
	_check(_deaths_of(71) == boss_deaths and _game.player_for(71).is_alive(),
		"and nobody else was touched")

	var again := await _say(_player, "!kill")
	_check(" ".join(again).contains("already dead"), "a second kill says she is already dead",
		" / ".join(again))
	_check(_deaths_of(73) == deaths + 1, "and counts nothing more")

	var no_session := GSCmdContext.console("", PackedStringArray())
	var _ran := _server.console.execute("kill", no_session)
	_check(_game.player_for(71).is_alive() and _game.player_for(72).is_alive(),
		"a console with no session kills nobody")

	var _respawned := await _say(_admin, "!respawn Ada")
	_check(_ada().is_alive(), "and she respawns the usual way")
	_done()


func _test_immunity_and_self() -> void:
	_section("immunity, and yourself")

	var refused := await _say(_moderator, "!slay Boss")
	_check(
		_game.player_for(71).is_alive() and " ".join(refused).contains("immunity"),
		"a moderator cannot slay an administrator", " / ".join(refused)
	)

	var _mine := await _say(_admin, "!noclip")
	_check(
		GSFpsAdminModifiers.is_noclipped(_game.player_for(71).controller),
		"a bare !noclip is the admin's own, and their own immunity does not refuse it"
	)
	var _mine_off := await _say(_admin, "!noclip off")
	_done()


## The two that are about a screen. What is asserted is the flag on the player and on the
## entity the netcode sends, because that is the whole of what the server decides; whether
## the owner's client — and only the owner's — receives it is `headless_net`'s, and what it
## looks like is `tools/screenshot.sh --admin`'s.
func _test_blind_and_beacon() -> void:
	_section("blind and beacon")

	_put_ada_on_the_floor()
	var blinded := await _say(_admin, "!blind Ada")
	_check(_ada().blinded, "!blind Ada blacks her screen out", " / ".join(blinded))
	_step(2)
	_check(
		(_module.bridge.behaviour_for(73) as Object).get("net_blind") == true,
		"and it is on the entity the netcode sends her"
	)

	# A blind is a spell. gs-moderation lifts it through the same handler when the time
	# is up, so what is checked is the flag, not the timer.
	var _lift := await _say(_admin, "!blind Ada off")
	_check(not _ada().blinded, "!blind Ada off lifts it")
	var _spell := await _say(_admin, "!blind Ada 0.2")
	_check(_ada().blinded, "!blind Ada 0.2 blinds her for a fifth of a second")
	await get_tree().create_timer(0.4).timeout
	_check(not _ada().blinded, "and it lifts on its own when the time is up")

	var lit := await _say(_moderator, "!beacon Ada")
	_check(_ada().beacon, "a moderator may !beacon Ada", " / ".join(lit))
	_step(2)
	var identity: GSNetIdentity = (_module.bridge.behaviour_for(73) as GSNetBehaviour).identity
	_check(
		identity != null and identity.always_relevant,
		"and a beaconed player is relevant to everybody, however far away"
	)

	# Both are about the person, not the body: a death is what a player being punished
	# would otherwise use to end one.
	var _blind_again := await _say(_admin, "!blind Ada")
	# She respawned a section ago and is still inside her spawn protection, which is the
	# case this was first written against and the case a slay was refused in.
	var slain := await _say(_admin, "!slay Ada")
	_check(
		not _ada().is_alive(),
		"a slay inside spawn protection kills: the effect and the ledger do not veto it",
		" / ".join(slain)
	)
	var _back := await _say(_admin, "!respawn Ada")
	_check(
		_ada().is_alive() and _ada().blinded and _ada().beacon,
		"a respawn keeps both, where it ends a freeze"
	)

	var _dark_off := await _say(_admin, "!blind Ada off")
	var _unlit := await _say(_admin, "!beacon Ada off")
	_step(2)
	_check(
		not _ada().beacon and not identity.always_relevant,
		"!beacon Ada off puts her back under the ordinary interest rules"
	)
	_check(
		not _module.services.mod_tools.is_active(&"73", GSModTools.ACTION_BEACON)
		and not _module.services.mod_tools.is_active(&"73", GSModTools.ACTION_BLIND),
		"and the tools' record agrees with the world"
	)
	_done()


func _test_reporting() -> void:
	_section("what an operator can see")

	var lines := await _say(_admin, "!modtools")
	var joined := " ".join(lines)
	_check(
		joined.contains("abilities") and joined.contains("noclip") and joined.contains("slay"),
		"!modtools lists what this game supports"
	)
	_check(
		joined.contains("blind") and joined.contains("beacon") and not joined.contains("refused   "),
		"including blind and beacon, and nothing is refused any more", " / ".join(lines)
	)

	var audited := FileAccess.get_file_as_string("%s/audit.jsonl" % SERVER_DIR)
	_check(
		audited.contains("\"noclip\"") and audited.contains("\"slay\""),
		"every action is in the server's audit log", "%d bytes: %s" % [audited.length(), audited.right(300)]
	)

	# Under the subject the tools file against — the moderation manager's own peer
	# mapping, a person rather than a userid that restarts at 1 every boot.
	var target_session: GSClientSession = _server.session_by_userid(73)
	var subject := _module.services.moderation.subject_for_peer(target_session.peer_id) \
		if target_session != null else "73"
	# An adopted session has no identity, and the tools then file under the userid.
	if subject == "":
		subject = "73"
	var history: Array[GSPunishment] = _module.services.moderation.history_for(subject)
	var slapped := false
	for record in history:
		if record.evidence.get("action", "") == "slap":
			slapped = true
	_check(slapped, "and on the player's own moderation history", "%d records" % history.size())
	_done()


## A `return` point is a place on a map, so a map change has to forget every one of them.
func _test_return_after_a_map_change() -> void:
	_section("return, across a map change")

	_put_ada_on_the_floor()
	var ada_key := StringName(str(_ada().player_id))
	var _brought := await _say(_admin, "!bring Ada")
	_check(
		_module.services.mod_tools.can_return(ada_key),
		"!bring Ada gives her somewhere to be returned to"
	)

	# The director's own signal, not `maps.change_to`: that waits on gs-map's sync
	# host for every peer to load the map, and a session adopted here has no peer, so
	# it never completes. What is under test is the module's answer to a change,
	# which is exactly what the signal reaches. The swap itself is headless_match's.
	var def := GSMapDef.new()
	def.id = &"dm_atrium"
	_module.maps.map_changed.emit(def)

	var answer := await _say(_admin, "!return Ada")
	_check(
		not _module.services.mod_tools.can_return(ada_key)
			and " ".join(answer).contains("nowhere"),
		"and afterwards !return has nowhere to put her",
		" / ".join(answer)
	)
	_done()


func _suicides_of(id: int) -> int:
	var record := _game.match_node.scoreboard.find(str(id))
	return record.suicides if record != null else -1


func _deaths_of(id: int) -> int:
	var record := _game.match_node.scoreboard.find(str(id))
	return record.deaths if record != null else -1
