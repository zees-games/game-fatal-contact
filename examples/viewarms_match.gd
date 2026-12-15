extends RefCounted
## headless_viewarms' hold on the match, split out for the file size gate.
##
## Warmup's end and a match's end both respawn everybody with the default loadout (gs-match `_prepare_round`, then the
## game's `apply_loadout`): landing mid-run, it put the knife and then the rifle in the hands of whichever weapon was
## being sampled, so the arms took the rifle's two-hand grip (incendiary look down, 0.58-1.06 m, on about 16 shard
## runs). Going live early made it worse (2026-12-15): twice a weapon the knife and rifle came back mid-run, under a
## replay that hid the arms, as a live match's end re-arms too. So the match is held where it is: no warmup end, no
## score or clock to end it.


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
