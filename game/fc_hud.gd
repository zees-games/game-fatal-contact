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


## Whether the full-screen scope has taken the screen this frame (the pieces below have faded out), so the score strip, the portraits, the slot list and the kill feed give way to it.
var _scope_full := false


func _prepare_death_label() -> void:
	death_label = _make_label("Death", Control.PRESET_CENTER_TOP, Vector2(0.0, 222.0))
	death_label.add_theme_font_size_override(&"font_size", 22)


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
