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


static func mvp_notice(best: GSPlayerScore) -> String:
	return "MVP: %s  -  %d kills, %d deaths, %d assists" % [best.display_name, best.kills, best.deaths, best.assists]
