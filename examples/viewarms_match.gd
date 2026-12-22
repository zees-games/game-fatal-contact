extends RefCounted
## headless_viewarms' hold on the match, split out for the file size gate.


## Holds [param client]'s match: a warmup that does not end, no score or time limit, and a player no bot can kill. The last is kept every
## frame: a round freeze lifting puts back the invulnerability it found (FcGame._release_from_round), which undid the suite's own, and a
## player shot dead mid-weapon failed that gun's checks with "inf m" and "0 samples".
static func hold(client: Node) -> void:
	var rules: GSMatchRules = _match(client).rules
	rules.warmup_sec = 86400.0
	rules.score_limit = 0
	rules.time_limit_sec = 0.0
	var _kept := client.get_tree().process_frame.connect(_keep_alive.bind(client))
	_match(client).respawn_due.connect(func(key: String, _at: GSSpawnPoint, _tick: int) -> void: print("  note  respawn of %s: %s" % [key, standing(client)]))


static func _keep_alive(client: Node) -> void:
	if not is_instance_valid(client):
		return
	var p: Node = client.get("player")
	if p != null and p.is_alive():
		p.health.invulnerable = true


## What the player holds and whether it lives, for a check that found no gun in the hands.
static func standing(client: Node) -> String:
	var p: Node = client.get("player")
	if p == null:
		return "no player"
	var held: Variant = p.arsenal.current()
	return "alive %s, holds %s, match %d, at %s" % [p.is_alive(), held.def.id if held != null else &"nothing", state(client), (p as Node3D).global_position.snapped(Vector3.ONE * 0.1)]


## Whether the match is in warmup or a live round (nothing between them re-arms) and the player is alive.
static func settled(client: Node) -> bool:
	var now: int = _match(client).state
	var p: Node = client.get("player")
	return (now == GSMatch.State.WARMUP or now == GSMatch.State.LIVE) and p != null and p.is_alive()


static func state(client: Node) -> int:
	return _match(client).state


static func _match(client: Node) -> GSMatch:
	return (client.get("game") as Node).get(&"match_node") as GSMatch

