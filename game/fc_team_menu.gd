extends RefCounted

const FcGame := preload("fc_game.gd")
const FcEffects := preload("fc_effects.gd")
const CHANNEL := "arena.teams"
## Colours for the sides past the stock pair, and for any a config names without a colour.
const PALETTE: PackedStringArray = ["#d94040", "#4073e6", "#40b85a", "#e6c040", "#a050d0", "#e68a30", "#40c8c8", "#d060a0"]
const NAMES: PackedStringArray = ["Red", "Blue", "Green", "Yellow", "Purple", "Orange", "Teal", "Pink"]
const TeamMenuServer := preload("res://addons/gs_team/runtime/gs_team_menu_server.gd")

## gs-team's menu rules; the adapters below are what make it arena's.
var server: RefCounted = TeamMenuServer.new()
var game: FcGame = null
var names_cvar: GSConVar = null
var colours_cvar: GSConVar = null
var max_cvar: GSConVar = null


## Binds `mp_teamswitch_*` and the team layout cvars (`mp_team_names`, `mp_team_colours`, `mp_team_max`), then wires the server to [param p_game].
func bind(p_game: FcGame, add: Callable, host: Object) -> void:
	game = p_game
	var flags := GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	var _switch: Variant = server.bind_cvars(add, flags)
	names_cvar = add.call("mp_team_names", "", "Team names, comma separated (Red,Blue,Green); more names than the mode has teams adds teams, no limit", flags)
	colours_cvar = add.call("mp_team_colours", "", "Team colours as #rrggbb, comma separated, in the same order as mp_team_names", flags)
	max_cvar = add.call("mp_team_max", "0", "Most players on one team (0 for no limit)", flags)
	for cv: GSConVar in [names_cvar, colours_cvar, max_cvar]:
		if cv != null:
			cv.changed.connect(apply_layout.unbind(2))
	server.teams_fn = rows
	server.state_fn = state
	server.join_fn = join
	server.spectate_fn = func(key: Variant) -> GSResult: return set_spectating(int(key), true)
	server.play_fn = func(key: Variant) -> GSResult: return set_spectating(int(key), false)
	server.window_fn = func(_key: Variant) -> bool:
		return game.match_node == null or not game.match_node.is_live()
	server.clock_fn = func() -> float: return game.sim_sec()  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
	var _installed: Variant = server.install(host)
	apply_layout()


## Offline: the same rules with their default values and no console; returns the offer and choose callables for [method GSMenu.use_teams], keyed to [param local_id_fn].
func bind_local(p_game: FcGame, local_id_fn: Callable) -> Array[Callable]:
	var none := func(_n: String, _v: Variant, _d: String, _f: int) -> Variant: return null
	bind(p_game, none, null)
	var offer := func() -> Dictionary: return server.menu_for(local_id_fn.call())
	var choose := func(id: String) -> GSResult: return server.request(local_id_fn.call(), id)
	return [offer, choose]


## Drops the callables that point back at this object, so the menu and its server can be freed.
func release() -> void:
	for cv: GSConVar in [names_cvar, colours_cvar, max_cvar]:
		if cv != null and cv.changed.is_connected(apply_layout.unbind(2)):
			cv.changed.disconnect(apply_layout.unbind(2))
	server.release()
	game = null


## Renames, recolours, resizes and (with more names than sides) adds teams; live, from the cvars.
func apply_layout() -> void:
	if game == null or game.match_node == null or game.match_node.teams == null:
		return
	var manager: GSTeamManager = game.match_node.teams
	var wanted: PackedStringArray = _list(names_cvar)
	var colours: PackedStringArray = _list(colours_cvar)
	var count := maxi(manager.teams.size(), wanted.size())
	var limit := int(max_cvar.get_string()) if max_cvar != null and max_cvar.get_string().is_valid_int() else 0
	while manager.teams.size() < count:
		var index := manager.teams.size()
		manager.teams.append(GSTeam.make(index + 1, _default_name(index), _default_colour(index)))
	for index in manager.teams.size():
		var team := manager.teams[index]
		if team.is_spectator:
			continue
		team.display_name = wanted[index] if index < wanted.size() and wanted[index] != "" else _default_name(index)
		team.abbreviation = team.display_name.substr(0, 3).to_upper()
		team.colour = Color.html(colours[index]) if index < colours.size() and Color.html(colours[index]) != Color() else _default_colour(index)
		team.max_players = maxi(0, limit)
	manager.reindex()


## Past the stock eight, "Team N" and a golden-ratio hue so neighbours stay distinct.
static func _default_name(index: int) -> String:
	return NAMES[index] if index < NAMES.size() else "Team %d" % (index + 1)


static func _default_colour(index: int) -> Color:
	if index < PALETTE.size():
		return Color.html(PALETTE[index])
	return Color.from_hsv(fmod(index * 0.618034, 1.0), 0.65, 0.9)


static func _list(cv: GSConVar) -> PackedStringArray:
	var out := PackedStringArray()
	if cv == null or cv.get_string().strip_edges() == "":
		return out
	for part in cv.get_string().split(","):
		out.append(part.strip_edges())
	return out


## One row per playing team: `{id, name, colour, count, max}`; empty in a free-for-all.
func rows() -> Array:
	var out: Array = []
	if game == null or game.match_node == null or game.match_node.teams == null:
		return out
	var manager: GSTeamManager = game.match_node.teams
	for team in manager.teams:
		if team.is_spectator:
			continue
		out.append({"id": team.id, "name": team.display_name, "colour": team.colour.to_html(false),
			"count": manager.count_on(team.id), "max": team.max_players})
	return out


func state(key: Variant) -> Dictionary:
	var record := game.match_node.scoreboard.find(str(key)) if game != null and game.match_node != null else null
	return {"team": game.team_of(int(key)) if game != null else 0, "spectating": record != null and record.spectating}


## Moves [param key] to [param team_id] (a player who was spectating comes back in); [param kill] also kills a living player, which scores nothing.
func join(key: Variant, team_id: int, kill: bool) -> GSResult:
	var id := int(key)
	var player := game.player_for(id)
	if player == null:
		return GSResult.fail(GSError.CODE_INVALID, "Player %d is not in the match." % id)
	var manager: GSTeamManager = game.match_node.teams
	var was_out := bool(state(key)["spectating"])
	# The menu server already applied the imbalance rule; the manager's own would refuse a second time.
	var kept := manager.max_difference
	manager.max_difference = 0
	var res := manager.assign(str(id), game._tick, team_id)
	manager.max_difference = kept
	if not res.ok:
		return res
	game.match_node.scoreboard.record_for(str(id)).spectating = false
	player.team = team_id
	if was_out:
		return _bring_back(id)
	if kill and player.is_alive():
		_silent_kill(id)
	return GSResult.success(team_id)


## Takes [param id] out of play (on) or back in (off), in any mode; a free-for-all player and a team member alike.
func set_spectating(id: int, on: bool) -> GSResult:
	var player := game.player_for(id)
	if player == null:
		return GSResult.fail(GSError.CODE_INVALID, "Player %d is not in the match." % id)
	var record := game.match_node.scoreboard.record_for(str(id))
	if on:
		record.spectating = true
		game.match_node.respawns.cancel(str(id))
		if player.is_alive():
			_silent_kill(id)
		GSLog.debug(CHANNEL, "spectating", {"id": id})
		return GSResult.success(id)
	record.spectating = false
	return _bring_back(id)


## The respawn's spawn sight queries the physics space, so on a server it waits for the next tick (gs_tick_gate.gd).
func _bring_back(id: int) -> GSResult:
	if game.player_for(id) == null:
		return GSResult.fail(GSError.CODE_INVALID, "Player %d is not in the match." % id)
	game.tick_gate.run(game.respawn_player.bind(id))
	return GSResult.success(id)


## A lethal hit from the world that leaves no death, streak or feed line behind: choosing a side is not a mistake to be scored.
func _silent_kill(id: int) -> void:
	var record := game.match_node.scoreboard.record_for(str(id))
	var deaths := record.deaths
	# A player placed in the warmup still wears their spawn protection; choosing a side ends it.
	game.end_spawn_protection(id)
	var damage := GSDamage.make(0, id, 100000.0, game.combat.damage_type(&"world"))
	damage.tick = game._tick
	# The server's own act, not a hit: warmup refuses every hit (99180233), and a player who chose Spectate
	# or a team there stayed alive in the arena with a body no one could see.
	damage.context[FcEffects.ADMIN_KILL] = true
	var _dealt := game.combat.apply_damage(damage)
	record.deaths = deaths
	game.match_node.respawns.cancel(str(id))
