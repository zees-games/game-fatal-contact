extends Node

const FcTickBudget := preload("fc_tick_budget.gd")
const FcSimHost := preload("fc_sim_host.gd")
const FcHostConsole := preload("fc_host_console.gd")
const FcAvatars := preload("fc_avatars.gd")
const FcViewArms := preload("fc_view_arms.gd")
const FcBindings := preload("fc_bindings.gd")
const FcBots := preload("fc_bots.gd")
const FcBrowser := preload("fc_browser.gd")
const FcTouch := preload("fc_touch.gd")
## Loaded when a link is built ([method _build_netcode]), never preloaded: the extras pull gs-chat,
## gs-voice and the map sync client (about 50 scripts, ~9 MB of MEMORY_STATIC), and an offline
## game never builds them.
const FC_CLIENT_EXTRAS := "res://game/fc_client_extras.gd"
const FcEvents := preload("fc_events.gd")
const FcWeaponSkins := preload("fc_weapon_skins.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcGame := preload("fc_game.gd")
const FcHud := preload("fc_hud.gd")
const FcHudGlance := preload("fc_hud_glance.gd")
const FcKillcamBodies := preload("fc_killcam_bodies.gd")
const FcSpectate := preload("fc_spectate.gd")
const FcKillcamShots := preload("fc_killcam_shots.gd")
const FcConfig := preload("fc_config.gd")
const FcContent := preload("fc_content.gd")
const FcMode := preload("fc_mode.gd")
const FcMap := preload("../maps/fc_map.gd")
const FcMapLighting := preload("../maps/fc_map_lighting.gd")
const FcMenus := preload("fc_menus.gd")
const FcMaps := preload("fc_maps.gd")
const FcModes := preload("fc_modes.gd")
const FcNetBridge := preload("fc_net_bridge.gd")
const FcPaths := preload("fc_paths.gd")
const FcProjectileView := preload("fc_projectile_view.gd")
const FcPlayer := preload("fc_player.gd")
const FcWeaponCommand := preload("fc_weapon_command.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")
const FcPresentation := preload("fc_presentation.gd")
const FcWeaponIcons := preload("fc_weapon_icons.gd")
const FcSpriteWeapon := preload("fc_sprite_weapon.gd")

## A playable game-fatal-contact: one local player, a camera, a HUD, menus and the keys.
##
## [b]Separate from [FcGame], which is the simulation and runs headless.[/b] A
## dedicated server never loads this. That split is the reason `headless_match` can play
## a whole deathmatch with no renderer and no window, and it is the reason this file is
## the only one in the project that mentions a `Camera3D` or an `InputEvent`.
##
## Until this existed, game-fatal-contact was the reference game with nothing to sit down at:
## `FcNetBridge` ran, `headless_net` drove it, and there was no camera rig, no input
## sampling, no renderer and no sound. Everything here is modelled on `AirdriftClient`,
## which is the one in this family proven over a real socket and in a browser.
##
## [codeblock]
## WASD          move                Space   jump (hold; auto-hop is on)
## Ctrl          crouch              Mouse1  fire
## R             reload              1..4    weapon slots  (wheel cycles)
## Tab (hold)    scoreboard          Esc     release the mouse, then the menu
## H             help
## [/codeblock]

const CHANNEL := "arena.client"

## The player pressed Leave on the Escape menu.
##
## [b]Announced, and acted on by gs-menu's stock Leave[/b] ([member GSMenu.leave_on_its_own],
## set in [FcMenus]): connected, it disconnects the client link, and the shell that loaded
## this client goes back to its own menu on the disconnect; solo on a desktop it quits. This
## signal is for an embedder that wants to know. Until 2026-10-11 nothing listened to it and
## the button did nothing.
signal leave_requested()

## The level and the local player's camera exist, so the frame shows the game and not an
## empty room. A shell that knows the contract (gs-server-deploy's `_watch_game_ready`)
## keeps its loading screen up until this, then draws every material once under it so the
## shaders compile there rather than at the first shot; see [method warm_up_items]. Emitted
## again after each map change. Nothing here depends on anyone listening.
signal ready_to_show()

## gs-game's platform layer: the load gate and its cover (held until the level, the local
## body and the camera exist, then the weapon materials drawn once under it), the browser
## filesystem flush, and [signal GSGameClient.input_blocked_changed] for the sampler. Not its
## settings, menu, console, pointer or board: Fatal Contact's are [FcMenus] and
## [FcPresentation], see [method _build_platform]. The root keeps `ready_to_show` and
## `warm_up_items` only because it declares its own signal (the gate then leaves it alone) and
## because a shell older than the gate asks the root's methods, not the gate.
var platform: GSGameClient = null
var gate: GSLoadGate

## Field of view, horizontal at 4:3. Fatal Contact shooter's number, not Godot's.
const FIELD_OF_VIEW := 100.0

const FcVehicleFollow := preload("fc_vehicle_follow.gd")

var game: FcGame = null
var player: FcPlayer = null
var hud: FcHud = null
## The Escape menu, its pages and the Tab board: gs-menu's ([FcMenus]).
var game_menu: GSMenu = null
## The Tab board's rows from gs-match. See [FcMenus.Board].
var board: FcMenus.Board = null
## The match summary opened the Tab board (rather than a held Tab), so the client closes it.
var _summary_board_open: bool = false
## The final killcam ([GSKillcamHost]): records every frame, plays before the summary.
var killcam: GSKillcamHost = null
## The shots that final killcam replays (flash, tracer, spark), recorded beside the bodies.
var killcam_shots: FcKillcamShots = null

## The kill view: the killer's replayed eye, in place of the death camera ([GSKillViewClient]).
var killview: GSKillViewClient = null

## Solo only: the server half of the kill view, run in this process (a connected game has the bridge's).
var solo_killview: GSKillViewSolo = null
var winner_reveal: GSWinnerReveal = null
var _reveal_hid: Dictionary = {}
## The player ids on the podium, best first, while the reveal stands their people there (an emote key plays on them).
var _podium_ids: Array[int] = []
var _seen_match_state: int = -1
## When the kill-cam last recorded the bodies (microseconds), for the `cl_killcam_hz` cap.
var _killcam_recorded: int = 0
## Applies gs-menu's stock settings this game does not apply itself: the window, V-Sync,
## the frame cap and render scale.
var applier: GSMenuApplier = null
var net: GSNetManager = null
var bridge: FcNetBridge = null
var link: Node = null

## Chat, voice and map changes: the client halves of what [FcServices] and
## [FcMapDirector] run on the server.
##
## [b]Null offline, deliberately.[/b] All three are about a server that is telling this
## client something, and an offline game has nobody to be told by. Building them anyway
## would open a microphone in a single-player match.
## An `fc_client_extras.gd`, typed as Node so the client does not compile it (see
## [constant FC_CLIENT_EXTRAS]).
var extras: Node = null

## Play alone even when a link is available. `--offline`.
@export var force_offline: bool = false

## How many bots to add when playing offline. Zero is an empty arena. `bot_quota` at the
## console changes it while playing (people + bots, as on a server); `-- --bots N` at launch.
@export_range(-1, 1, 1, "or_greater") var offline_bots: int = -1

var _offline := true
## Null leaves the engine cap where a tool set it (tools/timescale_probe.gd --legacy).
var _tick_budget: FcTickBudget = FcTickBudget.new()
## `--sim_host 1`: the solo game as a loopback server process this client joined, else null.
var _sim_host: FcSimHost = null
## The last map whose level this client drew; where a map it cannot load sends a solo game back to.
var _last_good_map_id: StringName = &""
## The console of that process; null in every other session.
var host_console: FcHostConsole = null
var _solo_binder: GSGameConfigBinder = null
var _workbench: Node = null
## The in-game map editor (F9) over the workbench; null without the addon.
var _map_edit: GSGameMapEditMode = null
## Asks a server whether this player may edit it (sv_workbench_remote); null offline.
var _workbench_remote: GSGameWorkbenchRemoteClient = null
## The profile rows the server broadcasts (an admin's edit reaches every client); null offline.
var _profile_link: GSNetProfileLink = null
var _profile_runtime: GSProfileRuntime = null
var _workbench_open := false
var _sampler: GSFpsSampler = null
## Refuses the sights for a moment after the local player is hit (sv_unscope_hit).
var _aim_break := GSFpsAimBreak.new()
var _hit_wobble_applied := Vector2.ZERO
## Aim sway and the held breath ([FcSway]).
var _sway := preload("fc_sway.gd").new()
## Degrees of a wall-run attach turn not yet applied to the view.
var _view_turn_left := 0.0
const VIEW_TURN_HALF_LIFE := 0.0315
var _fire := FcWeaponCommand.new()

## A weapon slot the player asked for this tick, or 0 for "no change". Cleared once
## sent — see [method _read_fire].
var _wanted_slot: int = 0

## gs-mobile's overlay ([code]fc_touch.gd[/code]); built on every client, shown only on touch.
var _touch: FcTouch = null
## The light on the eye and the other players' beams (gs-flashlight); the server owns on/off.
var flash: GSFlashlight = null
var flash_crowd: GSFlashlightCrowd = null
var _flash_ticks := 0
## Client ticks the use bit is still held after a press, so a tap that rose and fell between two polls (or two ticks the server folded into one) still gives the server an edge.
var _use_ticks := 0
var _flash_msec := -100000
var _flash_seen: Array = []
## Each player's beam as last drawn (player_id -> lit), so unlit bodies skip the muzzle and aim reads.
var _flash_lit_was: Dictionary = {}
## The lit others and their beams' native ids (none: the script places them), as the last look at every player found them,
## and what that look saw: [member FcPlayerState.flash_revision], the player count and whose eyes these are.
var _flash_lit: Array[FcPlayer] = []
var _flash_ids := PackedInt64Array()
var _flash_looked := Vector3i(-1, -1, -1)

## What the server last said was left on the clock, in seconds. Negative for "no
## limit", which is what `GSMatch.seconds_remaining` returns and what the HUD reads as
## "show the state name instead".
var _match_seconds_remaining: float = -1.0

## Seconds since the last position report. See `_process`.
var _report_timer: float = 0.0

## Whether the cursor is waiting for a click before it can be captured. Web only.
var _awaiting_click := false

## Who [member player] should be, whether or not that player exists yet.
##
## [b]HELLO names you and JOIN creates you, in that order.[/b] A client that resolved
## the player here and never tried again holds null for the whole session — and the
## list of what that breaks is the interesting part: the HUD binds by id and works, the
## camera follows the entity and works, movement works because `GSFpsSampler.sample`
## polls the `InputMap` rather than reading events, and *everything below the
## `player == null` guard in `_unhandled_input` does not*. A client that connects,
## draws, shows a live HUD and walks around, with a dead mouse and a dead keyboard.
## Airdrift shipped exactly that and a person had to report it.
var _watch_id: int = -1

## The session and map of the last HELLO, to tell a repeat from a join.
var _joined: String = ""

## The spectator's free camera while roaming, and the mouse motion not yet turned into a look.
var _free_cam: GSSpectatorFreeCam = null
var _roam_look: Vector2 = Vector2.ZERO

## Bots this client drives, offline only. Session id -> the bot's body.
var _bots: Dictionary = {}

## Their minds (FcBots.Mind), by session id: the same brain a server's bots run.
var _bot_minds: Dictionary = {}

## Names offline bots from gs-bot's pool, and keeps their number.
var _bot_roster := GSBotRoster.new()

## The next offline bot's session id.
var _next_bot_id: int = 100

## The meshes of the map currently drawn. Replaced on a map change.
var _level: Node3D = null
## The map [member _level] was drawn from, so an announcement of the same map need not draw it again.
var _level_map: FcMap = null
var _level_busy := false
## A menu map change is under way ([method change_from_menu]): one physics tick a frame until it is done.
var _changing := false
## A menu map change on the sim host: the server builds first, so the client's frames are traced from its announcement ([method _on_map_changed]).
var _trace_hosted_change := false
## The killer's screens whose spares setup still has to build, one a frame (`KillPovView.mount`).
var _pov_spares: Array[Node] = []
## The kill view's screen, whose arm rigs for the other players are built a few frames apart (`_warm_killer_arms_tick`).
var _killer_arms_pov: Node = null
var _killer_arms_wait := 0
## The stock figure models read on loader threads from the start of setup (`_request_figures`).
var _figure_loads: PackedStringArray = []

## The map's sun and environment (`FcMapLighting.build`), replaced with the level.
var _lighting: Node3D = null

## The weather on this level (`fc_weather_view.gd`), or null before the first level and in a build without gs_weather.
var weather_view: Node3D = null
## A disaster's shake at the camera, metres in camera space. gs-sim's GSSimMatchAirView writes it.
var disaster_shake := Vector3.ZERO

## gs-browser's client half, and the screen over it.
var browser: FcBrowser = null

## Settings, audio, effects and the console. Everything that belongs to the person at the
## keyboard rather than to the match.
var presentation: FcPresentation = null

## Weapon model files still to read into AwModelCache, under the gate or after it (_prewarm_models); next < 0 until started.
var _model_paths: Array = []
var _model_paths_next := -1
## How many of [member _model_paths] (the first) hold the cover; the rest are read after it drops.
var _model_paths_cover := 0
## Frames since the last deferred model read on the web ([method _models_late]).
var _model_late_gap := 0
## Next weapon whose drop bodies are parked again after a map change ([method _repool_drops]); < 0 when idle.
var _repool_next := -1
var _frame_at_usec := 0
## State of the load-gate warm-up, see [method _prewarm_tick]; empty when idle.
var _warm := {}
## True while the weapon warm-up runs deferred (`--cl_prewarm_defer 1`): no cover hold, small slices once the cover is open.
var _warm_deferred := false
## The weapon views a web client builds after the cover drops ([method _late_views_tick]); empty when none are left.
var _late_views := {}
## Ids of the weapons whose views are built (under the cover, late, or for a carried slot), so none is built twice.
var _views_done := {}
## The job that builds the views of weapons the local player carries that no view was built for yet ([method _carried_tick]); empty when idle.
var _carried := {}
var _carried_frames := 0
## Shot effects, charge balls and muzzle flashes built under the cover for every other player's hand
## ([method _fill_fx_pool]). A child of the client, so a map change keeps what is still parked.
var fx_pool: AwFxPool = null

## Microseconds of CPU each [method _prewarm_tick] phase spent in its own ticks (load timeline only).
var _warm_work_usec := {}

## Whether this client believes it is holding a prop.
##
## [b]A belief, not a fact, and the distinction is the whole reason props are not
## predicted.[/b] The server decides whether a grab happened; this is only what the
## next press of the same key should ask for. A rigid body's contact solver is not
## reproducible across machines, so a client that tracked a held prop's position
## locally would be corrected on every snapshot.
var _holding: bool = false

## The last `FcEvents.PropAct` a key asked the prop tool for, or -1. Noted before the
## request goes anywhere, so a suite with no server can see which key did what.
var last_prop_asked: int = -1

## The local player's hands, under their camera. Built on adoption.
var view_model: AwViewModel = null
var view_arms: Node3D = null
var _sprite_view: FcSpriteWeapon = null

## Every rocket and grenade in the air, drawn.
var projectile_view: FcProjectileView = null

## Where the dead lie: gs-player-char's ragdolls, built from each KILL's death (the server's
## pick) under [member FcGame.ragdoll_rules]. Client side.
var ragdolls: GSPlayerRagdolls = null

## The projectile layer whose detonations are being heard, so a new one is noticed.
var _heard_projectiles: RefCounted = null

## The slot in hand and the one before it, for Q. Read off the arsenal each tick, because
## the server decides what is in hand and a client that kept its own idea would switch
## "back" to a weapon the server already took away.
var _held_slot: int = 0
var _last_slot: int = 0
var _spent_throw := preload("fc_spent_throw.gd").new()
var _quick_nade := preload("fc_quick_nade.gd").new()


## When this player last died (ticks, msec); 0 before the first death.
var _died_at_ms := 0


const FcDeathEyes := preload("fc_death_eyes.gd")

## The look from your own dead body, or null.
var _death_eyes: FcDeathEyes = null


func _stop_death_eyes() -> void:
	if _death_eyes != null:
		_death_eyes.stop()
		_death_eyes = null
		if hud != null:
			hud.blood_dead = 0.0


## When the newest kill of anybody was seen.
var _last_kill_ms := 0


## Seconds of cl_finalkill_delay still to run since the last kill.
func _final_kill_left() -> float:
	if _last_kill_ms == 0:
		return 0.0
	return maxf(FcSpectate.finalkill_delay - float(Time.get_ticks_msec() - _last_kill_ms) / 1000.0, 0.0)


## The match is over and the final killcam is on its way: no kill view starts in front of it.
func _final_killcam_due() -> bool:
	return killcam != null and game != null and game.match_node != null and game.match_node.state == GSMatch.State.MATCH_END \
		and game.rule("killcam") > 0.0


## The KILL says so before the health does, and the match can end between the two.
func _note_own_death(victim: FcPlayer) -> void:
	_last_kill_ms = Time.get_ticks_msec()
	# The recording still has to hold the 3.5 s before the kill when the final killcam starts.
	if killcam != null:
		killcam.buffer.window_seconds = maxf(8.0, FcSpectate.finalkill_delay + 5.0)
	if victim == player:
		_died_at_ms = Time.get_ticks_msec()


## The KILL may have started the clock already: the death cam and the eyes count from it, not from the health.
func _start_death_clock() -> void:
	if _died_at_ms == 0 or Time.get_ticks_msec() - _died_at_ms > 2000:
		_died_at_ms = Time.get_ticks_msec()


## The death whose respawn you asked for while watching your body (its _died_at_ms).
var _respawn_asked_ms := -1


## Puts you back in the match, where the server lets you skip the kill view.
func _ask_respawn() -> void:
	if bridge != null:
		bridge.send_request(FcEvents.Ask.RESPAWN)
	elif solo_killview != null:
		var _skipped := solo_killview.skip()


## A fresh press while you watch your own body asks to respawn at once; the first quarter second is a jump you were already making.
func _skip_death_watch(event: InputEvent) -> bool:
	if player == null or player.health == null or player.is_alive() or game == null or not event.is_action_pressed(StringName(game.killview_rules.skip_action)):
		return false
	if _death_watch_left() <= 0.0 or Time.get_ticks_msec() - _died_at_ms < 250:
		return false
	_respawn_asked_ms = _died_at_ms
	_ask_respawn()
	return true


## Seconds of cl_killview_delay still to run since this player died: your own body is what you watch until then.
func _death_watch_left() -> float:
	if _died_at_ms == 0:
		return 0.0
	return maxf(FcSpectate.killview_delay - float(Time.get_ticks_msec() - _died_at_ms) / 1000.0, 0.0)

## How the match stands for the local player: 1 won, -1 lost, 0 a draw, watching or unknown.
func _match_result() -> int:
	if player == null or game.match_node.scoreboard == null:
		return 0
	var board: GSScoreboard = game.match_node.scoreboard
	# The mode being played: a networked client's own `mode` stays free-for-all.
	var played := game.displayed_mode()
	if played != null and played.is_team_mode():
		var mine := int(game.team_of(player.player_id))
		var best := board.leading_team()
		if mine <= 0 or best <= 0:
			return 0
		if board.team_score(mine) < board.team_score(best):
			return -1
		for team: int in board.team_scores():
			if team != mine and board.team_score(team) == board.team_score(mine):
				return 0
		return 1
	var own := board.find(str(player.player_id))
	if own == null or own.spectating:
		return 0
	return 1 if board.leader() == own else -1
