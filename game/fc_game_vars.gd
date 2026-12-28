@tool
extends "fc_game_state.gd"

const FcRustTick := preload("fc_rust_tick.gd")
const FcFlashlight := preload("fc_flashlight.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcHullGrid := preload("fc_hull_grid.gd")
const FcHullSides := preload("fc_hull_sides.gd")
const FcHullNear := preload("fc_hull_near.gd")
const FcHullRows := preload("fc_hull_rows.gd")
const FcNativeTick := preload("fc_native_tick.gd")
const FcShotStats := preload("fc_shot_stats.gd")
const FcActivityLane := preload("fc_activity_lane.gd")
const FcPlayerPass := preload("fc_player_pass.gd")
const FcRosterFill := preload("fc_roster_fill.gd")
const FcRosterLeave := preload("fc_roster_leave.gd")
const FcRosterTurn := preload("fc_roster_turn.gd")
const FcPostHeadPass := preload("fc_post_head_pass.gd")
const FcRosterReads := preload("fc_roster_reads.gd")
const FcLanePass := preload("fc_lane_pass.gd")
const FcSettledPass := preload("fc_settled_pass.gd")
const FcSpreadPass := preload("fc_spread_pass.gd")
const FcRespawnDelay := preload("fc_respawn_delay.gd")
const HULL_NEAR_SQ := 144.0

## Hurt grunts and screen blood: the server's `fc_hurt_voice*` and `fc_blood_screen*` cvars, followed by clients.
var hurt_rules := preload("fc_hurt_rules.gd").new()

## Aim sway and held breath: the server's `fc_sway*` and `fc_breath*` cvars ([FcSway]); null on older fc_weapons.
var sway_rules: RefCounted = preload("fc_sway.gd").make_rules()

## Beyond this a hull cannot touch one tick's sweep (top speed times a tick, plus both radii, with room to spare).
const HULL_REACH_SQ := 16.0

## The server gave a dead player an optional respawn delay ([FcRespawnDelay]); the bridge tells that client.
signal respawn_wait_started(victim: int, sec: float)

## A death is in the respawn queue: the kill view holds a person there while they watch their body.
signal death_queued(victim: int)

## The respawn delay by team, over `fc_respawn_delay_sec` (`fc_respawn_min` and friends); all 0 leaves that one alone.
var respawn_delay := FcRespawnDelay.new()

## The kill view (gs-replay's `mp_killview*`): on in this game. Bound by the module (REPLICATED), followed by the client.
var killview_rules: GSKillViewRules = _make_killview_rules()

## `sv_falldamage*`: landing hard hurts, except on a surf map (ramps land fast by design).
## On here, off in gs-combat's default; the server applies it, a client never does.
var fall_rules: GSFallDamageRules = make_fall_rules()

## Landing on a head (`sv_stomp*`, the cfg `stomp_*` keys); the numbers are copied from [member config] each tick.
var stomp := GSStomp.new()
## Where each player's saved loadouts are filed (a stable key when they have one).
var loadout_identity := FcLoadoutIdentity.new()

## Movement-dependent spread, recoil patterns and the spread crosshair (gs-game's opt-in; sv_spread_*, sv_recoil_*, on here).
var combat_feel: GSGameCombatFeel = _make_combat_feel()

## Shots fired against damage applied, per shooter (bots and players): the counter behind `fc_shot_stats`.
var shot_stats := FcShotStats.new()

## Ammo profiles (`cfg/game/game-fatal-contact/ammo`): what each gun's round can penetrate, read by the hitscan behaviour.
var ammo_types: GSWeaponAmmoTypes = _load_ammo_types()

const LOADOUT_COMMAND_SCRIPT := "res://addons/gs_loadout/integrations/gs_loadout_command.gd"

## A client behind a loading cover sets this and calls [method build_map_io_async], so the movers are not one long frame.
var defer_map_io := false
## What the server said of the map's movers before they were built here.
var map_held: RefCounted = preload("fc_map_held.gd").new()

## Seconds a control point or flag map holds its gates before the attack (`mp_setuptime`): -1 the map's own, 0 none.
var setup_sec := -1.0

## The tick that setup ends on, which holds the objectives until then; 0 for none. The host's ([code]fc_map_round.gd[/code]).
var setup_until := 0

## Server bot session ids start here; stats and progress never count them.
const BOT_SESSION_BASE := 900_000_000

# --- Vehicles ----------------------------------------------------------------

## Loaded the first time `fc_vehicles` is on, never before: off, no vehicle script is parsed.
const VEHICLES_SCRIPT := "res://game/fc_vehicles.gd"

## The vehicles node came or went, on either end; a client's view follows it.
signal vehicles_changed()

## `fc_vehicles`, `fc_bot_vehicle_drive`, `fc_bot_vehicle_ride`, `fc_vehicle_count_bots`.
var vehicles_on := false
var bot_vehicle_drive := true
var bot_vehicle_ride := true
## Whether bots count toward a vehicle pad's min_players and max_players.
var vehicle_count_bots := true
## Null while vehicles are off: the only thing a tick looks at.
var vehicles: Node = null

# --- Map props ---------------------------------------------------------------

const FcMapProps := preload("fc_map_props.gd")
const FcPropHulls := preload("../maps/fc_prop_hulls.gd")
const FcLevelProps := preload("fc_level_props.gd")
const FcTraceMirror := preload("fc_trace_mirror.gd")

## The map's physics props were built, on either end.
signal map_props_built()

## The converted map's crates and barrels; null when it has none.
var map_props: Node = null


## The solid the props were last built on: the editor's edits of another one are not for this map.
var _props_solid := 0
## A sliced build is under way, and whether the map editor changed the props meanwhile.
var _props_building := false
var _props_edited := false


## Builds them on the map's solid, once per map.
func _build_map_props() -> void:
	if map_props == null:
		_follow_prop_edits()
		map_props = FcMapProps.build(self)
		_map_props_ready()


## [method _build_map_props] behind the loading cover.
func _build_map_props_async(slice: GSFrameSlice) -> void:
	if map == null or map_props != null:
		return
	_follow_prop_edits()
	var solid := _props_solid
	_props_building = true
	var made: Node = await FcMapProps.build_async(self, slice)
	if solid != _props_solid:  # another map's build took over
		if made != null:
			made.free()
		return
	_props_building = false
	if made != null and map_props != null:
		made.free()
	elif made != null:
		map_props = made
		_map_props_ready()
	if _props_edited:
		map_phys_changed(String(map.id), is_authority)


func _follow_prop_edits() -> void:
	add_to_group(&"gs_map_phys")
	_props_solid = map.collision_root.get_instance_id() if map != null and is_instance_valid(map.collision_root) else 0
	_props_building = false
	_props_edited = false


func _map_props_ready() -> void:
	if map_props == null:
		return
	# The trace was bound to the solid before the editor's props were on it.
	if combat != null and combat.trace is GSTracePhysics:
		combat.trace.collision_mask |= GSPhysicsLayout.shooter_3d().layer_mask(&"prop")
	map_props_built.emit()


# hot-script: hook once an editor change
## gs-game's map layer (group `gs_map_phys`): the physics props of [param map_id] were edited, on the server's side
## ([param authority]) or a client's. Built again from the rows as they are now; the server then sends the whole state anew.
func map_phys_changed(map_id: String, authority: bool) -> void:
	if map == null or String(map.id) != map_id or authority != is_authority:
		return
	var solid: Variant = map.collision_root
	if not is_instance_valid(solid) or not (solid as Node).is_inside_tree() or (solid as Node).get_instance_id() != _props_solid:
		return
	if _props_building:
		_props_edited = true
		return
	_props_edited = false
	if not FcPropHulls.merge_rows(solid, map_id, authority):
		if map_props != null:
			map_props.carry_placed()
		return
	map_props = FcMapProps.drop(map_props)
	FcTraceMirror.reset()
	map_props = FcMapProps.build(self)
	if map_props != null:
		_map_props_ready()
	else:
		map_props_built.emit()
	if map.drawn_level != null:
		FcLevelProps.sync(map.drawn_level.get_ref(), solid)


# hot-script: hook into the native step, a map without props costs one null check
func _tick_map_props(delta: float) -> void:
	if map_props != null:
		map_props.tick(delta)


## Registers the vehicle cvars and keeps the game's node in step with `fc_vehicles`.
# hot-script: cvar registration, once when the module registers, never per tick
func add_vehicle_cvars(module: Object) -> void:
	var flags := GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED
	module.add_cvar("fc_vehicles", "1" if vehicles_on else "0", "Vehicles on the maps that have vehicle pads", flags) \
		.with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			vehicles_on = new_value.to_int() != 0
			sync_vehicles())
	module.add_cvar("fc_bot_vehicle_drive", "1" if bot_vehicle_drive else "0", "Bots may drive vehicles", flags) \
		.with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void: bot_vehicle_drive = new_value.to_int() != 0)
	module.add_cvar("fc_bot_vehicle_ride", "1" if bot_vehicle_ride else "0",
		"Bots board players' and each other's vehicles and man the guns", flags) \
		.with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void: bot_vehicle_ride = new_value.to_int() != 0)
	module.add_cvar("fc_vehicle_count_bots", "1" if vehicle_count_bots else "0",
		"Bots count toward a vehicle spawn's player range", flags) \
		.with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void: vehicle_count_bots = new_value.to_int() != 0)


## Makes or frees [member vehicles] to match [member vehicles_on].
# hot-script: runs on a cvar change or a RULES message, never per tick
func sync_vehicles() -> void:
	var wanted := vehicles_on and ResourceLoader.exists("res://addons/gs_vehicle/runtime/gs_vehicle_spawner.gd")
	if wanted == (vehicles != null):
		return
	if wanted:
		vehicles = (load(FcPaths.rebase(VEHICLES_SCRIPT)) as GDScript).new()
		vehicles.name = "Vehicles"
		vehicles.game = self
		add_child(vehicles)
	else:
		vehicles.shutdown()
		remove_child(vehicles)
		vehicles.queue_free()
		vehicles = null
	vehicles_changed.emit()


# --- Weather, wind and disasters ----------------------------------------------

const AIR_SCRIPT := "res://game/fc_air.gd"

## The air node was made, on either end; the client's view follows it.
signal air_made()

## The weather, wind and disasters, or null in a build without gs_weather and in a game no module drives.
var air: Node = null


## [member air], made now if this build can. [param rolls] on the end that decides the weather.
func make_air(rolls: bool) -> Node:
	if air == null and ResourceLoader.exists("res://addons/gs_weather/core/gs_weather_random.gd"):
		air = (load(FcPaths.rebase(AIR_SCRIPT)) as GDScript).new()
		air.name = "Air"
		air.game = self
		air.authority = rolls
		add_child(air)
		air_made.emit()
	return air


## Weather and flying bullets for a match no module drives, as a server has them by default.
func setup_air_offline() -> void:
	combat_feel.ballistics.enabled = true
	if make_air(true) != null:
		air.begin(self)


## Registers the weather, wind and disaster cvars and rolls the first weather.
func bind_air_cvars(module: Object) -> void:
	if make_air(true) != null:
		air.bind_cvars(module)
		air.begin(self)

## Rules about what a death and a body look like, carried in the same set as the
## movement ones (RULES) because a client draws them and the server owner sets them:
## `break_mode` 0 none / 1 limbs / 2 explode, `break_limbs`, `break_criticals_only`,
## `break_min_power` (the weapon power that takes the part it hit off, 0 to 1), and
## `fp_body` (your own body in first person). Defaults in [constant SHOW_DEFAULTS].
##
## `surf` and `surf_air_accelerate` ride the same set because a client PREDICTS with them:
## `surf` 1 plays a combat surf map with the genre's air control and 0 with Fatal Contact's own
## (`fc_surf`), `surf_air_accelerate` is that air control's `sv_airaccelerate`
## (`fc_surf_airaccelerate`). See [method map_movement].
##
## `nametags` and `hpbars` are the server's ceilings on when those tags draw (`mp_nametags`, `mp_hpbars`;
## masks of `fc_name_tag_rules.gd`, 1 = no limit).
##
## The tags' look is rules too (`mp_enemy_bar_mode`, `mp_enemy_name_mode`, `mp_hover_range`, `mp_hover_hold`, `mp_hover_fade`, `mp_team_bar_*`,
## `mp_show_team_names`, `mp_tag_fade_*`; see `fc_name_tag_rules.gd`). So are the team highlight's ceilings
## (`teammate_highlight`, `teammate_walls`; `mp_teammate_highlight`, `mp_teammate_through_walls`).
##
## `fp_arms` is the arm set every first-person view draws (`fc_fp_arms`): 0 each player's own look, N one stock set.
##
## `team_avatars` forces each side's body in a team mode (`fc_team_avatars`, 1) and `team_tint` is how far it
## turns toward the side's colour (`fc_team_tint`); see fc_team_bodies.gd.
## `team_body_a` / `team_body_b` bind a registered body (index into `team_bodies`) to the first and second
## side, -1 the config order; the app's avatars settings set them (fc_app_wiring.gd).
##
## `killcam` is the final killcam's seconds (`mp_killcam_time`, 0 off): clients play it, and the
## authority adds it to the match's end ([method _override_rules]).
const SHOW_RULES: PackedStringArray = ["break_mode", "break_limbs", "break_criticals_only", "fp_body", "mode_index", "surf", "surf_air_accelerate", "killcam", "max_unlag_ms", "fire_buffer", "nametags", "hpbars", "fp_arms", "team_avatars", "team_tint", "team_body_a", "team_body_b", "enemy_bar_mode", "enemy_name_mode", "hover_range", "hover_hold", "hover_fade", "team_bar_offset_y", "team_bar_width", "team_bar_height", "team_bar_style", "show_team_names", "tag_fade_start", "tag_fade_end", "teammate_highlight", "teammate_walls", "radar", "radar_team", "radar_enemy", "radar_always", "radar_shot_time", "radar_shot_fade", "radar_range", "radar_floor_height", "radar_floor_alpha", "radar_buildings", "break_min_power"]
const SHOW_DEFAULTS := {"break_mode": 1.0, "break_limbs": 1.0, "break_criticals_only": 0.0, "fp_body": 0.0, "surf": 1.0, "surf_air_accelerate": 150.0, "killcam": 7.0, "nametags": 1.0, "hpbars": 1.0, "fp_arms": 0.0, "team_avatars": 1.0, "team_tint": 0.32, "team_body_a": -1.0, "team_body_b": -1.0, "enemy_bar_mode": 0.0, "enemy_name_mode": 1.0, "hover_range": 80.0, "hover_hold": 0.35, "hover_fade": 0.25, "team_bar_offset_y": -0.1, "team_bar_width": 0.9, "team_bar_height": 0.11, "team_bar_style": 1.0, "show_team_names": 1.0, "tag_fade_start": 25.0, "tag_fade_end": 60.0, "teammate_highlight": 1.0, "teammate_walls": 1.0, "radar": 1.0, "radar_team": 1.0, "radar_enemy": 1.0, "radar_always": 0.0, "radar_shot_time": 2.5, "radar_shot_fade": 0.75, "radar_range": 30.0, "radar_floor_height": 2.5, "radar_floor_alpha": 0.35, "radar_buildings": 1.0, "break_min_power": 0.6}

## The mode a client is told is being played, for its banner and its keys. A client's own
## [member mode] is whatever it was built with and is never replaced — logic reads it —
## so what it shows comes from here. On the authority it is the mode.
var shown_mode: FcMode = null

var _roster: Array[FcPlayer] = []
var _roster_ids := PackedInt64Array()
## The players' last-active column (cvar sv_native_activity): the batched loop's activity notes in one gs-sim call.
var _activity := FcActivityLane.new()
## The players' pre-motor pass: body gate and ladder wish for the roster in one gs-sim call.
var _player_pass := FcPlayerPass.new()
## That call's rows filled from the players' own objects (cvar sv_native_fill), and its input hook.
var _roster_fill := FcRosterFill.new()
var _pc_input_fn := Callable()
## What that call's settled spans leave on their players (cvar sv_native_leave).
var _roster_leave := FcRosterLeave.new()
## What finishes the moving and fighting players of that call (cvar sv_native_turn_roster), and its pass for this tick.
var _roster_turn := FcRosterTurn.new()
var _pc_turns: Object = null
## Row k of the pass to its index in the batched loop.
var _pass_index := PackedInt32Array()
var _roster_dirty := true
## [method players]' list, made again when somebody joined or left since ([member _players_stale]).
var _players_typed: Array[FcPlayer] = []
var _players_stale := true
## Moves on every rebuild of [member _roster]: the native tick re-reads who plays only then.
var _roster_gen := 0
## Set by a client's bridge: names the players a gather outside the loop needs to test. Null: every one.
var hull_near: FcHullNear = null
## Turns what [member hull_near] names into hulls.
var hull_rows := FcHullRows.new(self)
## Roster index by player id, rebuilt with [member _roster].
var _roster_at: Dictionary[int, int] = {}
## [method _add_hulls_local]'s pair answers this tick, row-major by roster index: 0 unasked, 1 blocks, 2 passes.
var _pair_memo := PackedByteArray()
var _pair_memo_tick: int = -1
var _pair_memo_fn: Callable = Callable()
## Where the players stand, for [method solid_hulls_for] while the players' loop runs ([FcHullGrid]).
var _hull_grid := FcHullGrid.new()
## gs-sim's `GSSimHullWorld` for the players' loop ([method _begin_hull_world]), and its per-slot data.
## gs-sim's part of the tick under `sv_rust_tick`.
var _rust_tick := FcRustTick.new()
var _hull_world: Object = null
var _hull_world_data := PackedFloat64Array()
var _hull_sides := FcHullSides.new()
## The players' motors ticked in runs of one native call ([method _tick_players_batched]), and each roster slot's row and commands.
var _motor_batch: GSFpsMotorBatch = null
## Whether the motor batch's gs-player-controller has post_row, noted when it is made.
var _motor_post_row := false
## The commands of a player who sent none this tick, read only.
const _NO_PAIR: Array[Object] = []
var _batch_rows := PackedInt32Array()
var _batch_pairs: Array[Array] = []
## gs-sim's server tick (`sv_native_motor_state`): holds the batch's resident motor rows and the player table, stepped once a tick after the batched loop.
var _native_tick := FcNativeTick.new()
var _native_tick_on := false
## `sv_native_players`: gs-player-controller's batched call over every player's controller (null until first used, or
## without it), its controllers column, its three hooks (made once) and the tick's loop state they read.
var _ctl_batch: Object = null
var _ctl_controllers: Array[GSFpsController] = []
var _ctl_tried := false
var _pc_live_fn := Callable()
var _pc_post_fn := Callable()
var _pc_span_fn := Callable()
var _pc_span_post_fn := Callable()
var _pc_no_span := Callable()
var _pc_active_fn := Callable()
## Rows of the players whose whole turn the play statistics read this tick.
var _pc_readers := PackedInt32Array()
## Whether gs-player-controller's batch holds the span hooks this tick (`sv_native_walk`).
var _pc_spans_set := false
var _pc_ids: Array[int] = []
var _pc_shots: Array[GSShot] = []
var _pc_hull_world: Object = null
var _pc_post_from: GSFpsMotorBatch = null
var _pc_delta := 0.0
var _pc_knife := false
var _pc_surfing := false
var _pc_fine := false
var _pc_mark_due := false
## Fine probe only: when the last hook returned (0 none) and the motor batch's run count then.
var _pc_ret: int = 0
var _pc_runs: int = 0
## The rows pass's controller deltas (-1 leaves a row out), handed to gs-player-controller's batch each tick.
var _pc_deltas := PackedFloat64Array()
## `sv_native_post_head`: the players' post-head rows in one gs-sim call, run by the first row to finish after the
## motor batch's native run ([member _head_ids] the tick's roster, whose rows are [member _batch_rows]).
var _head_pass := FcPostHeadPass.new()
## The short loops over the players around the tick's other passes, in gs-sim.
var _reads := FcRosterReads.new()
var _head_due := false
var _head_ids: Array[int] = []
## `sv_native_weapon_lanes`: every player's weapon lane in one gs-sim call, run by the first row to finish, when the
## tick's commands are known.
var _lane_pass := FcLanePass.new()
var _lanes_due := false
## `sv_native_weapon_spread`: resting weapons' spread states, ticked in gs-sim at each [method _flush_posts].
var _spread_pass := FcSpreadPass.new()
## `sv_native_settled`: the whole turn of a settled player from one gs-sim answer.
var _settled_pass := FcSettledPass.new()
## `sv_native_walk`: neighbouring settled players taken in one gs-sim call.
var _walk_spans := preload("fc_walk_spans.gd").new()
## Every player's lane and turn from gs-sim's own rows (sv_native_walk_rows).
var _walk_rows := preload("fc_walk_rows.gd").new()
## The passes asked again after a player whose motor ran in script (sv_native_walk_held).
var _walk_held := preload("fc_walk_held.gd").new()
## The batched loop's motor edges for every player ([member FcHullGrid.events]): one row per player's tick, derived and dispatched after the loop.
var _tick_events := GSFpsTickEvents.new()
## The batched loop's idle weapon ticks waiting on one gs-sim posture call ([method _flush_posts]): its
## `GSSimPlayerPost`, the input rows (10 floats each) and each one's player, id and move command.
var _post_native: Object = null
## Which batched players are clear of the map's volumes this tick (cvar fc_mechanics_native).
var _volume_pre := preload("fc_volume_prefilter.gd").new()
var _post_in := PackedFloat64Array()
var _post_players: Array[FcPlayer] = []
var _post_ids := PackedInt64Array()
var _post_moves: Array[GSFpsCommand] = []
## How many of the rows above wait ([member FcPlayer.post_rows_lean] keeps the arrays at their largest size across ticks).
var _post_count := 0
## The idle weapons' batch ([member FcPlayer.weapon_idle_batch]): gs-sim's runner, its flat entries, each entry's player
## and each posted player's outcome.
var _idle_batch: Object = null
var _idle_entries: Array = []
var _idle_owners: Array[FcPlayer] = []
var _idle_outs: Array[GSWeaponOutcome] = []
var _demo_gated := false
## Whether this batched tick's players hand their move to the surf rides' [code]after[/code]: the tick's
## [code]begin_tick[/code] answered true, or the lean tick is off and each player syncs on its own.
var _surf_after := false


## Seconds added to ticks over the rate so second-based clocks read on across a rate change (fc_tick_rescale.gd).
var clock_shift: float = 0.0

## A number that changes with every join or leave, so a caller re-reads [method players] only then.
func roster_generation() -> int:
	_ensure_roster()
	return _roster_gen

## Rebuilds [member _roster] (the players by id, and their ids) after a join or a leave. The order is that of
## [method player_ids]: gs-sim answers by roster index, and the players' passes read those answers by that one.
func _ensure_roster() -> void:
	if not _roster_dirty:
		return
	_roster.clear()
	_roster_ids.resize(0)
	_roster_at.clear()
	for key: Variant in _players.keys():
		_roster_ids.append(int(key))
	_roster_ids.sort()
	for id: int in _roster_ids:
		_roster_at[id] = _roster.size()
		_roster.append(_players[id])
	_roster_dirty = false
	_roster_gen += 1
	_pair_memo_tick = -1
	_hull_grid.live = false
## The sorted ids of [member _players], rebuilt when somebody joins or leaves ([method player_ids]); empty means stale.
var _ids_cache: Array[int] = []

# --- Toys --------------------------------------------------------------------

## A toy's blast at its centre, m/s to a toy of up to 3 kg (gs-props' `blast`).
const TOY_BLAST_SPEED := 12.0

func _on_detonated_near_toys(at: Vector3, spawn: GSWeaponSpawn) -> void:
	if toys != null and is_authority and spawn != null:
		var _thrown := toys.blast(at, maxf(spawn.splash_radius, 2.0), TOY_BLAST_SPEED)

# hot-script: one trace for each toy in reach of an explosion
func _blast_sees(from: Vector3, to: Vector3) -> bool:
	return combat == null or combat.trace == null or combat.trace.line_of_sight(from, to)

## The sprint rules start from this game's own tunables, so loading them (for `sv_sprint_shoot` and `sv_sprint_barrel`) leaves the speeds as they were.
static func _make_combat_feel() -> GSGameCombatFeel:
	var feel := GSGameCombatFeel.new(true, true)
	feel.sprint_defaults(FcPlayer.fc_tunables())
	return feel

static func _load_ammo_types() -> GSWeaponAmmoTypes:
	var types := GSWeaponAmmoTypes.new()
	var _n := types.load_set(GSWeaponAmmoTypes.make_set("", "game-fatal-contact"))
	return types

# --- Players ---------------------------------------------------------------

static func make_fall_rules() -> GSFallDamageRules:
	var rules := GSFallDamageRules.new()
	rules.enabled = true
	# Wall-runs and ramps make drops routine here: a higher threshold, a cap, and no lethal speed.
	rules.threshold = 14.0
	rules.scale = 3.5
	rules.max_damage = 60.0
	return rules

static func _make_killview_rules() -> GSKillViewRules:
	var rules := GSKillViewRules.new()
	rules.enabled = true
	return rules

## `(mover_id, tick) -> PackedFloat64Array [at, older, span]`: the view [member remote_feet_fn] reads at for that mover, for
## gs-sim to read every other player at once (`FcNetBridge.remote_view`); empty: ask per player. Fills [member remote_wire].
var remote_view_fn: Callable = Callable()
## `[position extent, position bits, crouch bits]`: how `net_position` and `net_crouch` reach a client.
var remote_wire := PackedFloat64Array([2048.0, 19.0, 6.0])
