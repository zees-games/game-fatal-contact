extends "fc_events_scores.gd"

## The wire format for everything that is not a snapshot or an input.
##
## Encoders and decoders in pairs, because they have to be exact inverses and nothing
## checks that for you. `headless_net` round-trips every one of them, which is the only
## reason to be confident: **the two ends of a serialisation are exactly as capable of
## never meeting as the two ends of a wire**, and this family has shipped a stored voice
## mute that loaded back as a warning.
##
## [b]HELLO carries the tick rate, and the client is expected to adopt it.[/b] That
## sentence is the largest measured error in this family's history: Airdrift's client
## took its rate from `Engine.physics_ticks_per_second`, which a browser shell never
## sets, and ran at 60 against a 128-tick server — correction rate 0.96, and every run
## time wrong by 128/60. Do not add a second source for this number.

enum Kind {
	## Tick rate, who you are, the map, the rules, the server's current tick.
	HELLO,
	## A player joined, or is being described to a client that just connected.
	JOIN,
	## A player left.
	LEAVE,
	## Somebody was killed. Drives the kill feed.
	KILL,
	## The match state, the clock and the score limit changed.
	MATCH,
	## A player's score changed.
	SCORE,
	## Text for everybody: a vote, an admin's message, a refusal.
	NOTICE,
	## The map vote: a sound cue to play, or a second of the countdown before a ballot.
	##
	## Last, and it has to be: a kind is its index on the wire, and one inserted above
	## would renumber every kind after it for a client built a day earlier.
	VOTE,
	## A monster now exists, or is being described to a client that just connected: its
	## net id, its kind, where it is. Its movement comes in snapshots like a player's.
	##
	## After VOTE, for the reason VOTE gives: a kind is its index on the wire.
	NPC,
	## A monster is gone — killed, reclaimed or cleared.
	NPC_GONE,
	## A rocket or a grenade left somebody's hands: who, which weapon, from where, how
	## fast, and its fuse. The client flies a copy of it to draw, and decides nothing.
	## After NPC_GONE, for the reason VOTE gives.
	LAUNCH,
	## The server's movement rules that differ from the game's defaults: slide and launch
	## numbers, as key -> number. Sent after HELLO and again whenever one changes, because
	## a client predicting with different numbers mispredicts every slide.
	## After LAUNCH, for the reason VOTE gives.
	RULES,
	## Something dropped out of a body: its id, kind, value, where the body was and where it
	## lands. A client draws it; only the server decides who takes it.
	DROP,
	## A drop is gone: taken by a player, or by nobody (0) when it expired.
	TAKEN,
	## Your damage landed: on whom, how much, where, whether a headshot and whether it killed. To the
	## attacker alone, one per victim per tick (a shotgun's pellets summed). The hit marker and the damage
	## numbers are drawn from this and from nothing the client predicted.
	HIT,
	## What a kill earned: the killer, the victim, its points, the killer's streak and its
	## medals ([enum FcAwards.Medal]). To everybody, straight after the KILL it belongs to,
	## because the victim's screen names a nemesis from it.
	AWARD,
	## The map's toys: the map's id, then their net ids in toy order (both ends build the toys
	## in the same order from the map). When the server's are built, and to a joiner at signon.
	TOYS,
	## The jail's gate: whether the jail is on, how long a press holds the gate open and how long
	## it then stays shut (ticks), and the tick it was last opened (0 for never, else tick + 1).
	## A client's prediction asks the same function the server's does, and this is the one number
	## it cannot work out. When the gate is pressed or a rule changes, and to a joiner at signon.
	## After TOYS, for the reason VOTE gives.
	JAIL,
	## A simulated bullet left a muzzle (`sv_ballistics` on): its id, owner, weapon, origin and velocity.
	## The client flies the same path with GSWeaponTrajectory to draw a tracer; no position follows.
	BULLET,
	## A bullet hit or expired on the server: its id. The client's copy ends there rather than at its own range.
	BULLET_END,
	## The victim's kill view (`mp_killview`): the killer's recorded view as a clip, to the victim alone. A
	## var-encoded dictionary, because gs-replay owns the clip's shape and a copy here would drift from it.
	## After BULLET_END, for the reason VOTE gives.
	KILLVIEW,
	## A head stomp: who, on whom, the fall speed, where, and the sound and effect ids to present. To everybody.
	## After KILLVIEW, for the reason VOTE gives.
	STOMP,
	## A utility grenade's effect: a smoke cloud, a fire zone, or a blind for one player. To everybody.
	## After STOMP, for the reason VOTE gives.
	GRENADE_FX,
	## A weapon left a hand or a corpse (`sv_weapondrop`): its id, weapon, ammo, pose, throw, seconds left and whether it already lies still. Also one per lying weapon at signon.
	## After GRENADE_FX, for the reason VOTE gives.
	WEAPON_DROP,
	## A dropped weapon came to rest: its id and the pose to snap to.
	WEAPON_SETTLED,
	## A dropped weapon is gone: its id and who took it (0 for expiry or the cap).
	WEAPON_GONE,
	## A converted map's mover state (gs-map's io_snapshot, io_state or a batch of them), as UTF-8 JSON. One per tick while something moves, and the whole state at signon.
	## After WEAPON_GONE, for the reason VOTE gives.
	MAP_STATE,
	## A map's glass pane broke on the server: its model number (as the id) and 0. Also one per broken pane at signon.
	##
	## After MAP_STATE, for the reason VOTE gives.
	PANE_BROKEN,
	## A prop broke on the server: its material (as the kind id) and where, for the break effect. Not repeated at signon.
	##
	## After PANE_BROKEN, for the reason VOTE gives.
	PROP_BROKEN,
	## The capture-the-flag state (flags, carriers, scores, clock) as UTF-8 JSON: on change, every two seconds, and at signon.
	## A control point game sends `{"cp": <GSObjectiveManager.to_wire()>}` here instead. After PROP_BROKEN, for VOTE's reason.
	CTF,
	## Who is on which side: `id:team;id:team` text (empty in a free-for-all). A client's own
	## match put people on sides by its own join order, which is not the server's; this is the
	## server's answer, whenever it changes (a join, a team menu switch, a rebalance, a map
	## change) and to a joiner at signon.
	##
	## After CTF, for the reason VOTE gives.
	TEAM,
	## The last kind KIND_BITS has room for: a varint sub-kind, then its body (FcKnifeEvents.More).
	## Thrown knives are the first; later events go here as sub-kinds, after TEAM for the reason VOTE gives.
	MORE,
}

enum Ask {
	## I have loaded my scene and can receive. Tell me everything. [b]Nothing may be sent to a peer before this arrives.[/b] gs-server's signon
	## finishes and *then* the client builds its scene; everything sent in between
	## lands on a node that does not exist and is lost, one "Node not found" per call.
	READY,
	## Put me back in the match — the player pressed the respawn key.
	RESPAWN,
	## My display name, if the client wants one the server did not already know.
	NAME,
	## Do something with a prop: grab, release, freeze or punt.
	##
	## [b]An intent, not an action, and the whole reason gs-props needs one.[/b] A
	## rigid body's contact solver is not reproducible across machines, so props are
	## server-authoritative and unpredicted — a client that moved one locally would be
	## corrected on the next snapshot, every snapshot. The body carries what the
	## player did and where they were aiming; the server decides whether it happened.
	PROP_TOOL,
	## My field of view setting (horizontal degrees at 4:3, one byte), so the kill view I am the killer in draws through the same lens.
	FOV,
	## A console line from the owner of a solo server process (fc_net_host.gd); every other server drops it.
	HOST,
	## ATTACH puts one attachment on my gun or takes it off (`FcAttach.write_request`); FITTINGS is the saved set,
	## sent at join (`FcFittings.write_request`). Only the server fits, as the catalogue allows (`net_fitted`).
	ATTACH, VEHICLE, FITTINGS,
	## The vehicle my guided launcher is locked on, 0 for none (fc_gadgets.gd).
	LOCK,
}

## What a [constant Ask.PROP_TOOL] asks for.
enum PropAct {
	## Hold what I am looking at, and keep holding it.
	GRAB,
	## Let go.
	RELEASE,
	## Freeze what I am holding where it is.
	FREEZE,
	## Punt what I am looking at away from me.
	PUNT,
	## Pull what I am looking at towards me.
	PULL,
}

## Bits a prop action occupies. Three, which is eight — twice what there are.
const PROP_ACT_BITS := 3


## Whether every [enum PropAct] fits in [constant PROP_ACT_BITS]. What headless_net reads: the
## writer masks, so an act past the field would go out as a smaller one.
static func prop_acts_fit() -> bool:
	return int(PropAct.values().max()) < (1 << PROP_ACT_BITS)

const NAME_BYTES := 64
const TEXT_BYTES := 256
## Bits a weapon name occupies in a KILL. Short because it is a label, not an id.
const WEAPON_BYTES := 32

static func kind_name(kind: int) -> String:
	var names := Kind.keys()
	return String(names[kind]) if kind >= 0 and kind < names.size() else "?"

static func ask_name(ask: int) -> String:
	var names := Ask.keys()
	return String(names[ask]) if ask >= 0 and ask < names.size() else "?"


# --- HELLO -----------------------------------------------------------------

## Everything a client needs before it can mirror anything.
static func write_hello(
	tick_rate: int,
	session_id: int,
	peer_id: int,
	server_tick: int,
	map_name: String,
	score_limit: int,
	time_limit_sec: float,
	snapshot_rate: int = 0
) -> PackedByteArray:
	return GSSimFcEventWire.write_hello(tick_rate, session_id, peer_id, server_tick, map_name, score_limit, time_limit_sec, snapshot_rate)


static func read_hello(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_hello(reader)


# --- LEAVE -----------------------------------------------------------------

static func write_leave(session_id: int) -> PackedByteArray:
	return GSSimFcEventWire.write_leave(session_id)


static func read_leave(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_leave(reader)


# --- PROP_TOOL -------------------------------------------------------------

## What a player did with a prop tool, and where they were looking when they did it.
##
## [b]The aim is on the wire and the position is not.[/b] The server already knows
## where a player is — it simulated them — and a client that could name its own origin
## could grab a prop from across the map. The direction it cannot know, because a
## player's view between two ticks is theirs; so the direction is a claim, the origin
## is a fact, and `GSPropTool.target` is handed one of each.
##
## The direction is quantised the same way an aim is everywhere else here: two angles
## rather than three components, because a unit vector sent as three floats is three
## numbers that can fail to be a unit vector.
static func write_prop_act(act: int, yaw: float, pitch: float) -> PackedByteArray:
	return GSSimFcEventWire.write_prop_act(act, yaw, pitch)


static func write_fov(degrees: float) -> PackedByteArray:
	return GSSimFcEventWire.write_fov(degrees)


## The degrees a [constant Ask.FOV] body names, or 0 when it is short.
static func read_fov(reader: GSNetReader) -> float:
	return GSSimFcEventWire.read_fov(reader)


static func read_prop_act(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_prop_act(reader)


# --- KILL ------------------------------------------------------------------

## One line of the kill feed.
##
## The killer is a session id and **0 means the world** — a fall, a slay, a map hazard.
## Not the empty string this game uses internally for the same idea: a string on the
## wire for a value with exactly two shapes is a string somebody will put a name in.
## [param critical] is last and optional on the wire, like MATCH's score limit: a reader
## that finds the message ends before it reads a kill that was not one.
##
## [param death] (gs-player-char's [GSPlayerDeath]: the reaction the server picked, its
## seed, the shot's direction and damage) comes after it and is optional the same way, so
## an older client reads the kill without it (`GSPlayerDeath.write_to`). The parts that came off follow, plus one.
static func write_kill(
	killer_id: int, victim_id: int, weapon: String, headshot: bool, critical: bool = false,
	death: GSPlayerDeath = null
) -> PackedByteArray:
	return GSSimFcEventWire.write_kill(killer_id, victim_id, weapon, headshot, critical, death)


static func read_kill(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_kill(reader)


# --- MATCH -----------------------------------------------------------------

## [param score_limit] is last and optional on the wire: an extend raises it mid-match,
## and HELLO — the only other place it travelled — is sent once. A reader that finds the
## message ends before it keeps the limit it had.
static func write_match(
	state: int, remaining_ticks: int, round_number: int, score_limit: int = -1
) -> PackedByteArray:
	return GSSimFcEventWire.write_match(state, remaining_ticks, round_number, score_limit)


static func read_match(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_match(reader)


# --- SCORE -----------------------------------------------------------------

## A record's objective count (flag captures, hill holds): the sum of its mode counters, which on a client is the one SCORE carried.
static func objectives_of(record: GSPlayerScore) -> int:
	var total := 0
	for counter in record.extra:
		total += int(record.extra[counter])
	return total


## [param board]'s records best first by objectives (captures), then kills, fewest deaths, then key, so every machine agrees.
static func ranked_by_objectives(board: GSScoreboard) -> Array[GSPlayerScore]:
	var out := board.players()
	var counts := {}
	for record in out:
		counts[record.key] = objectives_of(record)
	out.sort_custom(func(a: GSPlayerScore, b: GSPlayerScore) -> bool:
		if counts[a.key] != counts[b.key]:
			return counts[a.key] > counts[b.key]
		if a.kills != b.kills:
			return a.kills > b.kills
		if a.deaths != b.deaths:
			return a.deaths < b.deaths
		return a.key < b.key
	)
	return out


## Every present player's counters and every team's score, so a client's scoreboard (the HUD,
## the Tab board) matches the server's. Rows are session id, kills, deaths, assists, score and
## objectives (captures: the sum of the record's mode counters).
static func write_scores(rows: Array[Dictionary], team_scores: Dictionary) -> PackedByteArray:
	return GSSimFcEventWire.write_scores(rows, team_scores)


# --- NOTICE ----------------------------------------------------------------

static func write_notice(text: String) -> PackedByteArray:
	return GSSimFcEventWire.write_notice(text)


static func read_notice(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_notice(reader)


# --- VOTE ------------------------------------------------------------------

## Bytes a cue id may occupy. An id, not a path: `vote_count` is ten.
const CUE_BYTES := 32

## A cue id (empty for none) and a countdown second (0 for none).
##
## [b]An id, never a file.[/b] What the id sounds like is the client's catalogue, so a
## server can name a cue a client has no sound for and the client plays nothing — which
## is gs-audio's rule for any id it does not know, and the right one for a noise.
static func write_vote(cue: String, seconds_left: int, runoff: bool) -> PackedByteArray:
	return GSSimFcEventWire.write_vote(cue, seconds_left, runoff)


static func read_vote(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_vote(reader)


# --- Requests --------------------------------------------------------------

static func write_name(display_name: String) -> PackedByteArray:
	return GSSimFcEventWire.write_name(display_name)


static func read_name(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_name(reader)


# --- NPC -------------------------------------------------------------------


## Where a monster may be when it is announced, in metres. Generous: the snapshot carries
## the real position a tick later; this only places the body it is drawn as.
const NPC_EXTENT := 4096.0


static func write_npc(net_id: int, kind_id: StringName, at: Vector3) -> PackedByteArray:
	return GSSimFcEventWire.write_npc(net_id, kind_id, at)


static func read_npc(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_npc(reader)


static func write_npc_gone(net_id: int) -> PackedByteArray:
	return GSSimFcEventWire.write_npc_gone(net_id)


static func read_npc_gone(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_npc_gone(reader)


# --- LAUNCH ----------------------------------------------------------------
#
# A projectile is not a replicated entity, and that is the cheap answer rather than the
# lazy one. Its flight is a pure function of where it started, how fast, and the map —
# `FcProjectiles` integrates it per tick against the analytic geometry both ends hold
# — so one event at the launch is the whole of it, where an entity would cost a snapshot
# field per tick for a second of flight that the client can work out itself. What a copy
# decides is nothing: a client's combat manager is not the authority, so its detonation
# draws an explosion and hurts nobody.

## How far from the origin a launch may be, and how fast it may go. A thrown grenade is
## under 25 m/s and the launcher's round 44; 64 leaves room without spending bits on it.
const LAUNCH_EXTENT := 4096.0
const LAUNCH_SPEED := 64.0


## RULES: a count, then (key, number) pairs. Keys are short and from a fixed list; a
## reader that meets one it does not know keeps going, so a newer server's extra rule
## costs an older client nothing but that rule.
const RULE_KEY_BYTES := 32


static func write_rules(rules: Dictionary) -> PackedByteArray:
	return GSSimFcEventWire.write_rules(rules)


static func read_rules(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_rules(reader)


static func write_jail(enabled: bool, open_ticks: int, cooldown_ticks: int, opened_at: int) -> PackedByteArray:
	return GSSimFcEventWire.write_jail(enabled, open_ticks, cooldown_ticks, opened_at)


static func read_jail(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_jail(reader)


static func write_drop(id: int, kind: int, value: int, from: Vector3, at: Vector3) -> PackedByteArray:
	return GSSimFcEventWire.write_drop(id, kind, value, from, at)


static func read_drop(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_drop(reader)


static func write_taken(id: int, taker: int) -> PackedByteArray:
	return GSSimFcEventWire.write_taken(id, taker)


static func read_taken(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_taken(reader)


static func write_launch(spawn: GSWeaponSpawn, weapon_index: int) -> PackedByteArray:
	return GSSimFcEventWire.write_launch(spawn, weapon_index)


static func read_launch(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_launch(reader)


## A spawn rebuilt from a read LAUNCH, with [param id] the weapon it came from.
static func spawn_from_launch(launch: Dictionary, id: StringName) -> GSWeaponSpawn:
	var spawn := GSWeaponSpawn.make(
		id, launch["origin"], launch["velocity"], int(launch["owner"])
	)
	spawn.gravity_scale = float(launch["gravity"])
	spawn.fuse_ticks = int(launch["fuse"])
	spawn.life_ticks = int(launch["life"])
	spawn.tick = int(launch["tick"])
	return spawn


# --- BULLET ----------------------------------------------------------------

## A bullet's speed bound on the wire (m/s): 16 bits over this span is 0.05 m/s a step.
const BULLET_SPEED := 1500.0


static func write_bullet(id: int, owner: int, weapon_index: int, origin: Vector3, velocity: Vector3) -> PackedByteArray:
	return GSSimFcEventWire.write_bullet(id, owner, weapon_index, origin, velocity)


static func read_bullet(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_bullet(reader)


static func write_bullet_end(id: int) -> PackedByteArray:
	return GSSimFcEventWire.write_bullet_end(id)


static func read_bullet_end(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_bullet_end(reader)


# --- HIT -------------------------------------------------------------------

## Hit points a HIT can carry. A rocket is 400 at most (`GSDamageRules.maximum`).
const HIT_MAX := 4095

## One victim's share of a tick's damage, for the player who dealt it.
##
## The point is quantised like a monster's, coarser: it places a number that rises off a
## body, and a centimetre is more than that needs.
##
## [param shot_tick] is the command tick the shot was fired on (the client's own tick for it, a late shot's
## too), or -1 for damage that is no one shot (a blast, a projectile). Appended last and read only when present,
## so an older peer's HIT still reads; a client matches a confirmation to its tap by it, never by "the latest tap".
static func write_hit(
	victim_id: int, amount: float, point: Vector3, headshot: bool, lethal: bool, shot_tick: int = -1
) -> PackedByteArray:
	return GSSimFcEventWire.write_hit(victim_id, amount, point, headshot, lethal, shot_tick)


static func read_hit(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_hit(reader)


static func write_stomp(
	attacker: int, victim: int, fall_speed: float, point: Vector3, sound: String, effect: String
) -> PackedByteArray:
	return GSSimFcEventWire.write_stomp(attacker, victim, fall_speed, point, sound, effect)


static func read_stomp(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_stomp(reader)


## [param fx] is an `FcGrenades.Fx`; [param victim] is the blinded player, 0 for a cloud or fire; [param strength] (0..1, five bits) is how hard a flash hit.
static func write_grenade_fx(fx: int, point: Vector3, radius: float, seconds: float, victim: int, strength: float = 1.0) -> PackedByteArray:
	return GSSimFcEventWire.write_grenade_fx(fx, point, radius, seconds, victim, strength)


static func read_grenade_fx(reader: GSNetReader) -> Dictionary:
	return GSSimFcEventWire.read_grenade_fx(reader)
