extends GSGameCheckSuite

const FcGame := preload("../game/fc_game.gd")
const FcHud := preload("../game/fc_hud.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcPacks := preload("../game/fc_packs.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcWeaponRoles := preload("../game/fc_weapon_roles.gd")

## A native build downloads the weapons pack and the avatar pack, and the player may uninstall either. With both gone a player still spawns into a match and walks about, is told which packs are missing, has no weapons and no body, and nothing logs an error.
## Run: [code]godot --headless --path . res://examples/headless_no_packs.tscn[/code]

const TICK_RATE := 64

var _errors: Array[String] = []


func _ready() -> void:
	GSLog.set_level(GSLog.Level.WARN)
	GSLog.signals().record.connect(_on_record)
	_run.call_deferred()


func _on_record(rec: Dictionary) -> void:
	if int(rec.get("level", 0)) >= GSLog.Level.ERROR:
		_errors.append("%s: %s" % [rec.get("channel", ""), rec.get("message", rec)])


func _cmd(forward: float, yaw: float) -> GSFpsCommand:
	var c := GSFpsCommand.new()
	c.yaw = yaw
	c.move = Vector2(0.0, forward)
	return c


func _run() -> void:
	print("game-fatal-contact: both optional packs uninstalled")
	# With the packs present first: nothing is said, and the state is what a build has by default.
	FcPacks.reset()
	FcWeaponRoles.clear()
	_check(FcPacks.weapons_installed() and FcPacks.avatars_installed(), "both packs count as installed by default")
	var base := FcGame.new()
	_check(FcPacks.notices(base.config).is_empty(), "nothing is said while both are installed")
	base.free()

	FcPacks.force_no_weapons = true
	FcPacks.force_no_avatars = true
	FcWeaponRoles.clear()

	var game := FcGame.new()
	game.tick_rate = TICK_RATE
	game.headless = true
	game.is_authority = true
	game.register_service = false
	add_child(game)
	var ok := game.setup(FcMap.dm_box()).ok
	_check(ok, "sets up with no packs")
	if ok:
		game.start(0)
		var added := game.add_player(1, "Walker")
		_check(added.ok, "a player joins")
		for i in TICK_RATE * 3:
			game.tick({})
		var p := game.player_for(1)
		_check(p != null and p.is_alive(), "the player is alive on a spawn")
		var start := p.controller.state.position
		for i in TICK_RATE * 2:
			game.tick({1: [_cmd(1.0, 0.0), GSWeaponCommand.new()]})
		var moved := p.controller.state.position.distance_to(start)
		_check(moved > 1.0, "and walks about (%.2f m)" % moved)

		_check(FcWeaponRoles.resolve(&"primary") == &"", "no role resolves to a weapon")
		_check(FcWeaponRoles.wire_ids().size() == 0 or FcWeaponRoles.pack_ids.is_empty(), "no pack adds weapons")
		var respawned := game.respawn_player(1)
		_check(respawned.ok, "a respawn works with empty hands", str(respawned))
		for i in TICK_RATE:
			game.tick({})
		_check(p.is_alive(), "and the player is alive after it")

		p.attach_body_mesh(Color.WHITE, null)
		_check(p.body_mesh != null and p.figure == null and p.body_mesh.get_child_count() == 0, "no avatar pack: no body is drawn for the player")

		var lines := FcPacks.notices(game.config)
		_check(lines.size() == 2, "a notice for each missing pack", str(lines))
		_check(lines.size() == 2 and lines[0].to_lower().contains("weapons") and lines[1].to_lower().contains("avatar"), "that names the weapons and the avatar pack")
		var hud := FcHud.new()
		add_child(hud)
		hud.notice(" ".join(lines))
		_check(hud.notice_label != null and hud.notice_label.text.to_lower().contains("weapons") and hud.notice_label.text.to_lower().contains("avatar"), "and the HUD shows them")
		hud.queue_free()

		game.config.no_weapons_notice = "NW"
		game.config.no_avatars_notice = ""
		FcPacks.force_no_avatars = false
		_check(FcPacks.notices(game.config) == PackedStringArray(["NW"]), "the lines come from the config, and only for what is missing")

	_check(_errors.is_empty(), "nothing logged an error", "; ".join(_errors))
	FcPacks.force_no_weapons = false
	FcPacks.force_no_avatars = false
	FcWeaponRoles.clear()
	game.queue_free()
	_report_sections(1, 1, 1, 16)
