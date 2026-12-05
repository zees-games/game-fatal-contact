extends RefCounted
## Wording for the end-of-match reveal and summary.


## Reveal rows for the top three of a ranked scoreboard.
## The podium's top three. [param portrait_of] (GSPlayerScore -> Texture2D or null) stands each player's head
## on their place (gs-ui 30's "avatar"; an older gs-ui ignores the key).
static func reveal_entries(ranked: Array, portrait_of := Callable()) -> Array:
	var entries: Array = []
	for row: GSPlayerScore in ranked.slice(0, 3):
		var entry := {"name": row.display_name, "score": "%d %s  %d %s" % [
			row.kills, "kill" if row.kills == 1 else "kills", row.deaths, "death" if row.deaths == 1 else "deaths"]}
		var face: Variant = portrait_of.call(row) if portrait_of.is_valid() else null
		if face is Texture2D:
			entry["avatar"] = face
		entries.append(entry)
	return entries


## The last kill's score event can land after the podium was built (24 on the banner, 25 on the board): while it
## is up, each score on [param board] sets the banner and the podium again. Text only; the animation runs on.
static func follow_scores(reveal: GSWinnerReveal, board: GSScoreboard) -> void:
	if reveal.has_meta(&"followed_board") and reveal.get_meta(&"followed_board") == board:
		return
	reveal.set_meta(&"followed_board", board)
	board.score_changed.connect(func(_record: Object) -> void:
		var entries := reveal_entries(board.ranked())
		if not is_instance_valid(reveal) or not reveal.is_active() or entries.is_empty():
			return
		reveal.name_label.text = String(entries[0]["name"])
		reveal.subtitle_label.text = String(entries[0]["score"])
		for i in mini(entries.size(), reveal.places.size()):
			(reveal.places[i]["name"] as Label).text = String(entries[i]["name"])
			(reveal.places[i]["score"] as Label).text = String(entries[i]["score"]))


static func mvp_notice(best: GSPlayerScore) -> String:
	return "MVP: %s  -  %d kills, %d deaths, %d assists" % [best.display_name, best.kills, best.deaths, best.assists]
