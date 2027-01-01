extends RefCounted
## Wording for the end-of-match reveal and summary, and the notices naming a map.

const FcMapsCatalogue := preload("fc_maps_catalogue.gd")


## Reveal rows for the top three of a ranked scoreboard. The podium's top three. [param figure_of] (GSPlayerScore -> Node3D or null) stands each
## player's whole person on their place (gs-ui 32's "figure", which the reveal frees); where it gives none, [param portrait_of] (GSPlayerScore ->
## Texture2D or null) stands their head (gs-ui 30's "avatar"; an older gs-ui ignores the key).
static func reveal_entries(ranked: Array, portrait_of := Callable(), figure_of := Callable()) -> Array:
	var entries: Array = []
	for row: GSPlayerScore in ranked.slice(0, 3):
		var entry := {"name": row.display_name, "score": "%d %s  %d %s" % [
			row.kills, "kill" if row.kills == 1 else "kills", row.deaths, "death" if row.deaths == 1 else "deaths"]}
		var person: Variant = figure_of.call(row) if figure_of.is_valid() else null
		if person is Node3D:
			entry["figure"] = person
			entries.append(entry)
			continue
		var face: Variant = portrait_of.call(row) if portrait_of.is_valid() else null
		if face is Texture2D:
			entry["avatar"] = face
		entries.append(entry)
	return entries


## Stands the top three of [param ranked] on [param reveal]'s places: the winner cheers and the others clap as the
## columns rise. Returns their player ids, best first, for [method podium_figure].
static func stand_podium(reveal: Node, ranked: Array) -> Array[int]:
	var ids: Array[int] = []
	for row: GSPlayerScore in ranked.slice(0, 3):
		ids.append(int(row.key) if row.key.is_valid_int() else 0)
	for i in ids.size():
		# Looped: the podium fades in about two seconds late, after a one-shot cheer or clap has ended and left an A-pose.
		var figure: Object = reveal.call(&"figure_of", i)  # perf-lint: allow dynamic_call once per podium, gs-ui 32 checked by the caller
		if figure != null and figure.has_method(&"play_action"):  # perf-lint: allow dynamic_call once per podium
			var _played: Variant = figure.call(&"play_action", &"cheer" if i == 0 else &"clap", true)  # perf-lint: allow dynamic_call once per podium
	return ids


## The person an emote key plays on for [param who]: on the podium (while [param reveal] stands [param ids]) the one
## standing on their place, here and (relayed) on every client; else their own figure.
static func podium_figure(reveal: Node, ids: Array[int], who: Object) -> Object:
	var place := ids.find(int(who.get(&"player_id"))) if reveal != null and reveal.call(&"is_active") else -1  # perf-lint: allow dynamic_call once per emote press
	var standing: Variant = reveal.call(&"figure_of", place) if place >= 0 else null  # perf-lint: allow dynamic_call see above
	return standing if standing is Node3D else who.get(&"figure")


## The last kill's score event can land after the podium was built (24 on the banner, 25 on the board): while it
## is up, each score on [param board] sets the banner and the podium again. Text only; the animation runs on.
static func follow_scores(reveal: GSWinnerReveal, board: GSScoreboard) -> void:
	if reveal.has_meta(&"followed_board") and reveal.get_meta(&"followed_board") == board:
		return
	reveal.set_meta(&"followed_board", board)
	board.score_changed.connect(func(_record: Object) -> void:
		if not is_instance_valid(reveal) or not reveal.call(&"is_active"):  # before the ranking, which is every player's
			return
		var entries := reveal_entries(board.ranked())
		if entries.is_empty():
			return
		reveal.name_label.text = String(entries[0]["name"])
		reveal.subtitle_label.text = String(entries[0]["score"])
		for i in mini(entries.size(), reveal.places.size()):
			(reveal.places[i]["name"] as Label).text = String(entries[i]["name"])
			(reveal.places[i]["score"] as Label).text = String(entries[i]["score"]))


static func mvp_notice(best: GSPlayerScore) -> String:
	return "MVP: %s  -  %d kills, %d deaths, %d assists" % [best.display_name, best.kills, best.deaths, best.assists]


## The notice on joining a server: the map's name, never the id it travels under ("Connected to adanti", footage 21:33).
static func connected_notice(map_name: String) -> String:
	return "Connected to %s" % FcMapsCatalogue.pretty_name(map_name)


## The notice at the start of a map, crediting [param author] (empty: nobody). A manifest's author can go on about
## which variant of which map this is in brackets; that part is for its page, not for two lines of the screen.
static func now_playing_notice(map_name: String, author := "") -> String:
	var who := author.get_slice(" (", 0).strip_edges()
	return "Now playing %s%s." % [map_name, ", by %s" % who if who != "" else ""]


static func map_unavailable_notice(id: String, reason: String) -> String:
	return "Could not load map %s: %s" % [FcMapsCatalogue.pretty_name(id), reason]
