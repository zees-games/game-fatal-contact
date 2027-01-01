extends GSSpectatorHost

const FcRosterReads := preload("fc_roster_reads.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")

## Where a dead player looks.
##
## [b]Fatal Contact has killed people since the day it was written and had nowhere for them
## to look.[/b] A dead player's camera stayed where their body fell, which is the one
## thing a first-person game must not do: the corpse is on the floor, so the view is on
## the floor, and the two seconds before respawn are spent looking at a wall from ankle
## height.
##
## The camera part is four lines. The part that matters is that the **server** decides
## who may watch whom: this game defaults to own-team-only, so a dead player cannot
## call out the other side's positions, and the delay is available for a server that
## wants one.
##
## [codeblock]
## var spectate := FcSpectate.new()
## spectate.game = game
## add_child(spectate)
## spectate.setup()
## # on the client, once a frame:
## camera.global_transform = spectate.camera_for(str(my_id))  # keys are strings
## [/codeblock]

const CHANNEL := "arena.spectate"

## The death camera outlasts [member killview_delay] by this, so the freeze camera on the killer never
## shows for the frame before the kill view takes over. Never shorter than [constant DEATH_CAM_LEAST]: the clip itself
## arrives half a second after the death.
const DEATH_CAM_SLACK := 0.25
const DEATH_CAM_LEAST := 1.0

## Seconds your own falling body is watched after you die, before the kill view and the final killcam
## (cl_killview_delay). 0 starts them at once.
static var killview_delay := 2.0

## Seconds between a match's last kill and the final killcam, whoever died (cl_finalkill_delay). 0 starts it at once.
static var finalkill_delay := 4.0

## Typed as its native base on purpose: a typed reference back to fc_game.gd closes a
## preload cycle, and GDScript never frees the parser trees of scripts in a cycle (CI perf-smoke mem_mb).
var game: Node = null
var _participant_ids: Array[int] = []
var _participant_keys := PackedStringArray()
## Ticks between two looks at every spectator's target when no death, spawn or departure asks for one.
const RECHECK := 16


func setup() -> GSResult:
	if game == null:
		return GSResult.fail(GSError.CODE_STATE, "FcSpectate needs a game.")

	# [b]Authoritative on a client too, over its own camera and nothing else.[/b] This
	# game's server sends no spectator views — a client learns of a death from the KILL
	# event and of a respawn from the replicated health — so a MIRROR here would be one
	# nobody tells anything, and a mirror runs no timers: the death camera it was handed
	# would never hand over. The client runs the same rules from the same mode over the
	# players it already draws, and decides nothing the server has to trust; what the
	# server enforces is what it replicates. See gs-spectate's docs/design.md, on mirrors.
	authoritative = true
	# The game's own object, so the cvars the module binds (and a client follows) are the
	# rules in use.
	rules = game.spectate_rules
	_adopt_tuning()

	var res := super.setup()
	if not res.ok:
		return res.wrap("arena spectate")

	# By name: a pinned gs-spectate from before these has no such members.
	manager.set(&"recheck_ticks", RECHECK)
	var walks: Variant = manager.get(&"native")
	if walks != null:
		walks.players_fn = _plain_players
		walks.plain_fn = FcRosterReads.is_plain

	# Once per game, and INFO because it is the policy an admin is asked about: "why
	# can I only watch my own team" has its answer in this line.
	GSLog.info(CHANNEL, "spectating is set up", {
		"own_team_only": manager.rules.force_camera == 1,
		"roaming": manager.rules.roaming_permitted(),
		"death_cam_ticks": manager.rules.death_cam_ticks,
		"authoritative": manager.authoritative,
	})

	# The authority's signals. A networked client emits neither — gs-combat resolves no
	# death on a mirror and gs-match's respawn queue runs on the authority — so a client
	# is fed by the bridge instead: [method on_kill_event] and [method client_tick].
	if not game.player_killed.is_connected(_on_killed):
		game.player_killed.connect(_on_killed)
	if not game.player_spawned.is_connected(_on_spawned):
		game.player_spawned.connect(_on_spawned)

	return GSResult.success(null)


## [b]force_camera and allow_roaming are deliberately not set[/b]: they are the operator's
## (`mp_forcecamera`, `mp_freeroam`) and default to anybody-may-watch with free roam on.
## Until 2026-10-21 a team mode forced own-team-only here, which also switched roaming off
## with nobody having said so.
func _adopt_tuning() -> void:
	tick_rate = game.tick_rate
	death_cam_seconds = _death_cam_length()
	freeze_cam_seconds = 1.5
	chase_distance = 3.5
	chase_height = 0.9
	history_seconds = 4.0
	eye_height = FcPlayerTunables.eye_height_m()


## The camera timers are seconds turned into ticks at setup; a client whose server runs another
## rate adopts it after setup (HELLO), so the bridge calls this again or the death camera would
## last the default rate's tick count at the new rate (1 s became 2 s at 33 Hz).
func retime() -> void:
	if manager != null:
		_adopt_tuning()
		manager.rules = tune_rules(game.spectate_rules)


## Your own body stays in frame while the camera is on it. Through `set`: a gs-spectate below level 5 has no rule.
func _tune_rules(r: GSSpectatorRules) -> GSSpectatorRules:
	r.set(&"death_cam_on_body", true)
	return r


## What the final killcam adds to the match's end, [param killcam] seconds long: the wait for it and the replay.
# hot-script: rules runs on an event: death camera or match end set up. Per-tick work here: WRITE IT IN RUST.
static func end_extra(killcam: float) -> float:
	return killcam + finalkill_delay if killcam > 0.0 else 0.0


static func _death_cam_length() -> float:
	return maxf(killview_delay + DEATH_CAM_SLACK, DEATH_CAM_LEAST)


func _channel() -> String:
	return CHANNEL


func on_leave(id: int) -> void:
	left(str(id))
