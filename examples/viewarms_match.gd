extends RefCounted
## headless_viewarms' hold on the match, split out for the file size gate.


## Holds [param client]'s match: a warmup that does not end and no score or time limit.
static func hold(client: Node) -> void:
	var rules: GSMatchRules = _match(client).rules
	rules.warmup_sec = 86400.0
	rules.score_limit = 0
	rules.time_limit_sec = 0.0


## Whether the match is in warmup or a live round (nothing between them re-arms) and the player is alive.
static func settled(client: Node) -> bool:
	var now: int = _match(client).state
	var p: Node = client.get("player")
	return (now == GSMatch.State.WARMUP or now == GSMatch.State.LIVE) and p != null and p.is_alive()


static func state(client: Node) -> int:
	return _match(client).state


static func _match(client: Node) -> GSMatch:
	return (client.get("game") as Node).get(&"match_node") as GSMatch

