@tool
extends "fc_hud_build.gd"

const FcFlagView := preload("fc_flag_view.gd")
const FcHudAppPoints := preload("fc_hud_app_points.gd")
const FcControlPoints := preload("fc_control_points.gd")
const FcCpView := preload("fc_cp_view.gd")
const FcMode := preload("fc_mode.gd")
const Spans := preload("fc_process_spans.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")

## Builds every widget for [param p_game] (null: a render tool or a suite building the HUD alone).
func build(p_game: FcGame) -> void:
	game = p_game

	_build_widgets()
	_build_feedback()
	_prepare_death_label()
	_prepare_points()

	# No match, nothing to score: a render tool or a suite building the HUD alone.
	strip.visible = game != null
	portraits.visible = false  # the ranked row left the top of the screen; Tab shows the ranking

	if game != null:
		game.player_killed.connect(_on_kill)


## Where each piece of the HUD draws, in frame pixels: what it puts on screen, not its
## `Control`'s box (the feed's box is 460 wide; its rows are as wide as their names). Only
## pieces drawn now. What `headless_presentation` checks for overlap on small frames.
func footprints() -> Dictionary:
	var out := {}
	var pieces := {
		"scores": strip, "portraits": portraits, "feed": feed, "vitals": vitals,
		"ammo": ammo, "slots": slots, "abilities": abilities, "hints": hints,
		"prompt": slide_label, "medals": medal_row,
		"control_points": control_points, "radar": radar,
	}
	for key: String in pieces:
		var piece: Control = pieces[key]
		if piece == null or not piece.is_visible_in_tree():
			continue
		var local: Rect2 = piece.call(&"footprint")
		if local.has_area():
			out[key] = piece.get_global_transform() * local
	for label: Label in [notice_label, objective_label, death_label, points_label, app_points_label]:
		if label != null and label.is_visible_in_tree() and label.text != "":
			out[String(label.name)] = label.get_global_rect()
	return out


## Points the HUD at a player. Called on every spawn.
##
## The widgets hold a `Callable` that reads `player`, so re-pointing this one field
## repoints all of them. Binding each widget to a body would mean rebinding six
## callables every time someone respawns, and the one that got missed would show the
## previous life's health for ever.
func follow(p_player: FcPlayer) -> void:
	player = p_player


## Puts a kill on the feed.
##
## Public because on a NETWORKED client nothing local scores anything: `game.player_killed`
## fires on the server, and the client learns about a kill from an `FcEvents.Kind.KILL`
## event. `FcClient` rebuilds the entry and calls this; the signal path below is the
## offline and listen-server one. Both end in the same place deliberately — a feed that
## looked different depending on how the kill arrived would be two feeds.
func show_kill(entry: GSKillFeed.Entry) -> void:
	_on_kill(entry)


func _on_kill(entry: GSKillFeed.Entry) -> void:
	if feed == null:
		return

	var me := str(player.player_id) if _live() else ""

	feed.add_kill(
		entry.killer_name if entry.killer_key != entry.victim_key else "",
		_name_colour(entry.killer_key, entry.killer_team, me),
		entry.cause,
		cause_label(entry.cause),
		entry.victim_name,
		_name_colour(entry.victim_key, entry.victim_team, me),
		entry.headshot,
		me != "" and (entry.killer_key == me or entry.victim_key == me)
	)


## Fills the feed from kills that happened before this HUD existed.
##
## What a client joining a match in progress needs, and what a HUD rebuilt after a
## settings change needs. `GSKillFeed` is bounded and keeps its entries, so the last
## few are always available -- taking them is one call and not having it is a feed that
## is empty until the next person dies.
func catch_up(since_tick: int = -1) -> int:
	if game == null or feed == null:
		return 0

	var entries := (
		game.match_node.feed.recent(feed.max_lines) if since_tick < 0
		else game.match_node.feed.since(since_tick)
	)

	for entry in entries:
		_on_kill(entry)

	return entries.size()


## Everything the strip, the portrait row and the text lines show, off the frame path ([constant SLOW_PERIOD]).
func _present_slow() -> void:
	if Engine.is_editor_hint() or game == null or strip == null:
		return
	present_scores()
	# No ranked portrait row at the top any more (owner): the ranking is the Tab board's.
	# [method present_portraits] stays for a suite or tool that draws the row on purpose.

	if objective_label != null:
		objective_label.text = _objective_line()
	if control_points != null:
		control_points.present(control_point_rows())
	FcCpView.follow(game.objectives)
	if carry_label != null:
		var carrying := carrying_flag_text()
		carry_label.text = carrying
		carry_label.visible = carrying != ""


## One row per control point in line order (owner, capturing side, progress, locked), or
## none outside that layout. Public so a suite can read what the row draws.
func control_point_rows() -> Array[Dictionary]:
	var rows := FcControlPoints.rows_of(game.objectives)
	if _setup_left() > 0.0:
		for row in rows:
			row["locked"] = true
	return rows


## Seconds until the map lets its gates go, 0 outside a setup phase.
func _setup_left() -> float:
	return game.map_io.rounds.setup_left() if game.map_io != null else 0.0


## The clock, the two scores, the target and the mode, into the strip. Public so a render
## tool or a suite can put it up without a frame.
func present_scores() -> void:
	# The override first, when there is one.
	#
	# [b]A networked client's own `GSMatch` never runs.[/b] Nothing ticks it, so
	# `seconds_remaining()` is derived from `_ticks_in_state` against a `_current_tick`
	# that is still 0 — a number nothing ever wrote, not a stale one. A connected
	# browser client showed "IDLE" for ever while the server was playing a round.
	# `FcClient` writes the server's figure here from the MATCH event.
	var remaining := (
		remaining_override if not is_nan(remaining_override)
		else game.match_node.seconds_remaining()
	)
	var clock := (
		String(GSMatch.State.keys()[game.match_node.state]).capitalize() if remaining < 0.0
		# Rounded up, so the clock never says 0:00 with time left (gs-ui's; Fatal Contact's own
		# rounded down until).
		else GSScoreStrip.clock_text(remaining)
	)
	var mode := game.displayed_mode()
	# The target and the mode are not drawn under the strip (owner): the Tab board's header
	# carries them ([method FcMenus.Board.match_facts]).
	var setup := _setup_left()
	if setup > 0.0:
		strip.show_clock(GSScoreStrip.clock_text(setup), setup <= 10.0, "Setup", "")
	else:
		strip.show_clock(clock, remaining >= 0.0 and remaining <= 30.0, "", "")

	var board := game.match_node.scoreboard
	var me := str(player.player_id) if _live() else ""
	var mine_record: GSPlayerScore = board.find(me) if me != "" else null
	# The sides from the game, not the match: a client's own match (solo's too) never has teams; the server's arrive as TEAM events.
	if mode != null and mode.is_team_mode():
		var sides: Array[GSTeam] = []
		for side in game.teams():
			if not side.is_spectator:
				sides.append(side)
		if sides.size() >= 2:
			# Your side first: on the left, next to the clock, as the genre has it.
			var mine := game.team_of(player.player_id) if _live() else 0
			for i in sides.size():
				if sides[i].id == mine:
					sides.push_front(sides.pop_at(i))
					break
			var rows: Array[Dictionary] = []
			for side in sides:
				rows.append({"tag": _side_tag(side), "score": _side_score(side), "colour": side.colour})
			if rows.size() == 2:
				_show_scores(int(rows[0]["score"]), int(rows[1]["score"]), rows[0]["tag"], rows[1]["tag"], rows[0]["colour"], rows[1]["colour"])
			else:
				strip.show_teams(rows)
			return
	# A free-for-all: you, and whoever is ahead of you (behind you, when you lead).
	var other: GSPlayerScore = null
	for record in board.ranked():
		if record.present and record != mine_record:
			other = record
			break
	var leading := mine_record != null and (other == null or mine_record.score >= other.score)
	_show_scores(
		mine_record.score if mine_record != null else 0, other.score if other != null else 0,
		"YOU", "%s  %s" % ["2ND" if leading else "1ST", other.display_name.to_upper() if other != null else "-"],
		FcHudGlance.BLUE, FcHudGlance.RED)


## The ranked row under the strip: a portrait, rank and kill count per player; in a mode scored by objectives ranked by captures, then kills, and
## showing both. Yours is kept in the last place when you rank below what is shown. A scoreboard record's head: their own avatar, or the stock one
## their key picks; null headless or before the cache is built. The ranked row and the winner's podium both draw these.
func portrait_of(record: GSPlayerScore, now := false) -> Texture2D:
	if portrait_cache == null or record == null:
		return null
	var id := int(record.key) if record.key.is_valid_int() else 0
	var who := game.player_for(id) if id != 0 else null
	var avatar: GSAvatar = who.avatar if who != null and who.avatar != null \
		else FcAvatars.stock_avatar(StringName(FcGame.storage_key(id)))  # perf-lint: allow alloc only the podium and scoreboard, once per presentation, for a player with no avatar
	return portrait_cache.portrait(id, avatar, now)


## A scoreboard record's whole person for the podium, as the match drew them: their side's body, else their own
## look ([method FcTeamBodies.look_of], what [FcPlayer] wears), idling. Built when the reveal stands it on its
## place (the figure builds in the tree, as every body does); the reveal owns and frees it.
func podium_figure_of(record: GSPlayerScore) -> Node3D:
	if record == null:
		return null
	var id := int(record.key) if record.key.is_valid_int() else 0
	var who := game.player_for(id) if id != 0 else null
	var avatar: GSAvatar = who.avatar if who != null and who.avatar != null \
		else FcAvatars.stock_avatar(StringName(FcGame.storage_key(id)))  # perf-lint: allow alloc three people once per match end
	var look := FcTeamBodies.look_of(avatar, StringName("arena-player-%08d" % id), game.team_of(id) if id != 0 else 0, id)  # perf-lint: allow all a name and look for three people once per match end
	var person := GSHumanoidFigure.new()  # perf-lint: allow alloc three people once per match end
	person.name = "Podium%d" % id  # perf-lint: allow string_build three people once per match end
	person.auto_animate = true
	var _built := person.ready.connect(person.build.bind(look, 1.8), CONNECT_ONE_SHOT)  # perf-lint: allow dynamic_call three people once per match end
	return person


func present_portraits() -> void:
	var entries: Array[Dictionary] = []
	var me := str(player.player_id) if _live() else ""
	var mode := game.displayed_mode()
	var teams := mode != null and mode.is_team_mode()
	var objective := mode != null and mode.objective_layout != &""
	var order: Array[GSPlayerScore] = []
	for record in (FcEvents.ranked_by_objectives(game.match_node.scoreboard) if objective else game.match_node.scoreboard.ranked()):
		if record.present:
			order.append(record)
	var ids: Array = []
	for i in order.size():
		var record := order[i]
		var shown := i < FcHudGlance.Portraits.MAX_SHOWN
		if not shown and record.key != me:
			continue
		var id := int(record.key) if record.key.is_valid_int() else 0
		var side := _team_colour(game.team_of(id)) if teams and id != 0 else Color(0, 0, 0, 0)
		var entry := {
			"name": record.display_name, "rank": i + 1, "kills": record.kills, "me": record.key == me,
			"objectives": FcEvents.objectives_of(record),
			"ring": side if side.a > 0.0 else Color(1, 1, 1, 0.85),
			"colour": Color.from_hsv(fmod(float(id) * 0.37, 1.0), 0.55, 0.85),
			"texture": portrait_of(record),
		}
		if shown:
			entries.append(entry)
			ids.append(id)
		else:
			entries[entries.size() - 1] = entry
			ids[ids.size() - 1] = id
	portraits.show_players(entries, objective)
	if portrait_cache != null:
		portrait_cache.keep_only(ids)


## The key list's setting (`hud_key_hints`): first, always or off, and how long "first" keeps it up (`hud_key_hints_sec`, 0 = forever).
## Set by the client each frame: a menu, the Help page or another panel is open over the HUD.
var overlay_open := false
var hint_mode: StringName = &"first"
var hint_seconds: float = 30.0
var _hints_since_msec := -1

var _carried_arsenal: GSWeaponArsenal = null
var _carried_rev := -1
var _carried_value := 0

## The signatures of what the slot rows and the key hints last showed ([method present_gear]); -1 forces a rebuild.
var _rows_sig := -1
var _hints_sig := -1

## The rows [method _present_slots] and [method _present_hints] refill on a change; both widgets keep a copy.
var _slot_rows: Array[Dictionary] = []
var _hint_rows: Array = []


func _present_slots(live: bool) -> void:
	var rows := _slot_rows
	rows.clear()
	if live and player.arsenal != null:
		for index in player.arsenal.slots():
			var held := player.arsenal.slot_at(index)
			if held != null:
				rows.append({"slot": index, "id": held.def.id, "name": held.def.display_name,
					"key": String(keys.get(SLOT_KEYS[index] if index < SLOT_KEYS.size() else &"", String.num_int64(index)))})
	slots.show_slots(rows, player.arsenal.current_slot() if live and player.arsenal != null else 0)


func _present_hints(loadout_menu: bool) -> void:
	var shown := _hint_rows
	shown.clear()
	shown.append_array([["Scoreboard", keys[&"scoreboard"]], ["Menu", keys[&"menu"]], ["Help", keys[&"help"]],
		["Maps", keys[&"maps"]]])
	# The loadout's key only where there is a loadout menu: an older shell, or a mode that
	# hands out the weapons, has none to open.
	if String(keys.get(&"loadout", "")) != "" and loadout_menu:
		shown.append(["Loadout", keys[&"loadout"]])
	shown.append_array([["Chat", keys[&"chat"]], ["Slide", keys[&"slide"]]])
	hints.show_hints(shown)


## Whether the full-screen scope has taken the screen this frame (the pieces below have faded out), so the score strip, the portraits, the slot list and the kill feed give way to it.
var _scope_full := false


func _prepare_death_label() -> void:
	death_label = _make_label("Death", Control.PRESET_CENTER_TOP, Vector2(0.0, 222.0))
	death_label.add_theme_font_size_override(&"font_size", 22)


func _prepare_points() -> void:
	if points_label == null:
		# Top left: a count, not something to watch.
		points_label = _make_label("Points", Control.PRESET_TOP_LEFT, Vector2(0.0, 8.0))
		points_label.grow_horizontal = Control.GROW_DIRECTION_END
		points_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		points_label.offset_left = 8.0
		points_label.add_theme_color_override(&"font_color", Color(1.0, 0.82, 0.25))
		_place_points()
	if app_points_label == null:
		app_points_label = _make_label("AppPoints", Control.PRESET_TOP_LEFT, FcHudAppPoints.OFFSET)
		app_points_label.grow_horizontal = Control.GROW_DIRECTION_END
		app_points_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		app_points_label.offset_left = 8.0
		app_points_label.add_theme_color_override(&"font_color", FcHudAppPoints.INK)
		_place_points()


func _place_points() -> void:
	if points_label != null:
		points_label.offset_left = 8.0 + _points_shift.x
		points_label.offset_top = 8.0 + _points_shift.y
	if app_points_label != null:
		app_points_label.offset_left = 8.0 + _points_shift.x
		app_points_label.offset_top = FcHudAppPoints.OFFSET.y + _points_shift.y


## The count [method _present_points] last wrote into its label.
var _points_shown := -1


## The two row buffers [method present_abilities] alternates between.
var _ability_rows_a: Array[Dictionary] = []
var _ability_rows_b: Array[Dictionary] = []

## Each ability's icon, looked up once: the buttons are rebuilt every frame, the path is not.
var _ability_icons: Dictionary[StringName, Texture2D] = {}

func _ability_icon(id: StringName) -> Texture2D:
	if not _ability_icons.has(id):
		_ability_icons[id] = FcHudGlance.warm_hud_icon(id)  # once per id; a missing icon caches null too
	return _ability_icons[id]


## What the followed player carries, as a line for the screen: "YOU HAVE THE RED FLAG - TAKE IT TO YOUR BASE", or "" when they carry nothing.
func carrying_flag_text() -> String:
	if game == null or game.objectives == null or game.objectives.ctf == null or not _live():
		return ""
	var ctf: GSObjectiveCtf = game.objectives.ctf
	var me := str(player.player_id)
	for flag in ctf.flags():
		if flag.state == GSObjectiveFlag.State.CARRIED and flag.carrier == me:
			return "YOU HAVE THE %s FLAG - TAKE IT TO YOUR BASE" % FcFlagView.name_of(flag.home_team())
	return ""



