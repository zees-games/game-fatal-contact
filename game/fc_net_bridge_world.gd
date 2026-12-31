extends "fc_net_bridge_players.gd"

const FcTickRescale := preload("fc_tick_rescale.gd")

## The bridge's world events, score mirroring and a hitscan rewind's per-target pieces. Split out of fc_net_bridge_link.gd for file size.


## How far, in ticks, a shot's view tick may sit outside its bracket and still be blended in it.
const SHOT_BRACKET_SLACK := 0.2
## How far, in ticks, a shot's view tick may sit before its bracket's older end and still be clamped onto it.
const SHOT_STALL_TICKS := 1.0

## Why the last [method _shot_source] gave the ring (empty when it did not), for [member FcGame.shot_debug]'s line.
var shot_ring_why := ""

## The client's own tick rate comes from the SERVER, and from nowhere else. [b]This is the largest measured error in this family's history.[/b] Airdrift's client took its rate from `Engine.physics_ticks_per_second`,
## which a browser shell never sets (60 against a 128-tick server): correction rate 0.96, prediction never converging, every replicated time wrong by the ratio of the rates. HELLO always carried the number; nothing read it back.
## All four copies move together, the engine's among them: the fraction a renderer interpolates at is a fraction through a PHYSICS frame, a fraction through a tick only while the two rates agree.
func _adopt_tick_rate(rate: int, snapshot_rate: int = 0) -> void:
	if rate <= 0 or game == null or net == null:
		return

	var old := game.tick_rate
	game.set_tick_rate(rate)
	# About the predicted tick: a client's game never ticks. The kept rollbacks hold old-rate stamps.
	FcTickRescale.apply(game, old, rate, self, _tick)
	game.map_held.release(game)
	if old != rate:
		for behaviour: FcPlayerNet in _behaviours.values():
			behaviour.forget_rollbacks()
	net.config.tick_rate = rate
	# The server's own number when HELLO carried one (sv_snapshot_rate), else derived as before.
	net.config.snapshot_rate = snapshot_rate if snapshot_rate > 0 and snapshot_rate <= rate else FcGame.snapshot_rate_for(rate)
	net.config.interpolation_buffer = FcGame.client_interp_buffer(net.config.snapshot_rate)
	# A copy taken at setup() that writing the config does not touch.
	net.clock.tick_rate = rate
	if game.spectate != null:
		game.spectate.retime()
	# gs-net API 7 has GSNetClock.adopt_tick_rate(), which also raises the engine's step cap to a quarter second of ticks (a client under 16 fps ran fewer ticks than the server at 128 Hz).
	# A shell built before it gets the same rule here, as game-airdrift does; remove this branch when the oldest shell is API 7.
	if GSAddonApi.build_level("gs_net") >= 7:
		GSNetClock.adopt_tick_rate(rate)
	else:
		Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, ceili(0.25 * float(rate)))
		Engine.physics_ticks_per_second = rate


## Puts in play the weapons of the set a RULES message names, before the mode and loadouts it brings are built. The
## packs themselves came first ([constant FcKnifeEvents.More.WEAPON_PACKS]), where a missing one is refused.
func _follow_weapon_set(told: Dictionary) -> void:
	var set_told := FcContent.Roles.WeaponSet.from_rules(told)
	if not set_told.is_empty():
		FcContent.Roles.follow_set(set_told)
