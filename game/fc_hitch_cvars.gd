## Client cvars for the frame-hitch fixes (nightly perf-400fps-32bots-1): each turns a reuse or a load-time warm-up
## on; 0 puts back the older path, built on first use.
extends RefCounted

const ScopeGlass := preload("res://addons/fc_weapons/view/aw_scope_glass.gd")
const VIEW_MODEL_SCRIPT := "res://addons/fc_weapons/view/aw_view_model.gd"

## cl_scoreboard_reuse: the Tab board refills its drawn rows (gs-menu 24's reuse_rows) instead of building ~1300 Controls a refresh.
static var scoreboard_reuse := true
## cl_scoreboard_native: the Tab board ranks in gs-sim's GSSimScoreRank and prepares its snapshot shallow (gs-menu 26); 0 sorts and deep-copies in script.
static var scoreboard_native := true
## cl_killview_cache: the kill view keeps a parked view model per weapon in a player's hand (up to KILLVIEW_RIGS, oldest unheld out) and swaps to one mid-replay.
static var killview_cache := true
## cl_scope_prewarm: the scope's lens, housing and glass are built and drawn once under the load cover.
static var scope_prewarm := true
## cl_killview_warm_all: under the load cover the kill view holds every weapon in the art table once, not only the guns
## whose views are built there, so a killer's gun outside that set is not equipped cold on the kill screen (killview_equip).
static var killview_warm_all := true
## cl_drop_pool: a dropped weapon's pickup body is taken from a parked pool rather than built when it lands.
static var drop_pool := true
## cl_scope_release: a put-away scope gives back its lens picture (fc-weapons AwScopeGlass.release_stowed) and every lens shares one
## environment (share_environment). 0 keeps a 384-pixel MSAA target per stowed scoped gun and an environment per lens.
static var scope_release := true:
	set(value):
		scope_release = value
		ScopeGlass.release_stowed = value
		ScopeGlass.share_environment = value
## cl_equip_reuse: a build pushed out of a view's cache, or left by a freed view (a kill-view rig past the cap), goes to the shared store
## for the next view to take (fc-weapons aw_equip_cache.gd spill_evicted); the shared store is capped at [constant SHARED_PER_WEAPON] builds
## a weapon, and a kill-view rig keeps [constant KILLVIEW_RIG_KEEPS] put-away build of its own. 0 frees them, the store unbounded and 6 a rig, as before.
static var equip_reuse := true:
	set(value):
		equip_reuse = value
		_EquipCache.spill_evicted = value
		apply_store_cap()
## cl_trail_share: thrown-knife streaks share one material, gradient and glint (made and drawn under the load cover); 0 builds them per knife.
static var trail_share := true
## cl_native_trails: thrown-knife streaks, weapon tracers and map sprite trails made from now on sample and draw in gs-sim; 0 runs their script loops.
static var native_trails := true:
	set(value):
		native_trails = value
		_switch_addons(ADDON_TRAILS, value)
## The addon ribbons cl_native_trails switches: script, then its static switch.
const ADDON_TRAILS: Dictionary[String, StringName] = {
	"res://addons/gs_map/bsp/gs_map_trail.gd": &"native_trail",
	"res://addons/gs_weapon/runtime/gs_weapon_tracers.gd": &"native_tracers",
}
## cl_native_voice: voice streams opened from now on code, resample, gate and mix their samples in gs-sim; 0 runs the script loops.
static var native_voice := true:
	set(value):
		native_voice = value
		_switch_addons(ADDON_VOICE, value)
## cl_native_map_vis: maps loaded from now on decide their drawn chunks and props in gs-sim; 0 walks clusters, items and lights in script.
static var native_map_vis := true:
	set(value):
		native_map_vis = value
		_switch_addons(ADDON_MAP_VIS, value)
const ADDON_MAP_VIS: Dictionary[String, StringName] = {"res://addons/gs_map/bsp/gs_map_visibility.gd": &"native_walk"}
const ADDON_VOICE: Dictionary[String, StringName] = {"res://addons/gs_voice/runtime/gs_voice_native.gd": &"native"}
## cl_drop_warm: every weapon's drop look and a kill's point, health and ammo pickups drawn for real ahead of the camera under the load
## cover, so their lit, fogged pass compiles there (a first battle_rifle drop was 9 shader compiles, 71 ms); 0 leaves only the collected warm-up.
static var drop_warm := true

## cl_scoreboard_warm: the Tab board draws its rows once while hidden, once the cover lifts and again when the roster has grown by
## SCOREBOARD_WARM_GROWTH, so the first open (a match end's board, 2.4-3.6k Controls in one net step at 64 players) only refills them; 0 builds them on that open.
static var scoreboard_warm := true
## Roster growth, in players, that draws the hidden board again.
const SCOREBOARD_WARM_GROWTH := 8

const _EarlyReads := preload("fc_early_reads.gd")
const _EquipCache := preload("res://addons/fc_weapons/view/aw_equip_cache.gd")
## Shared-store builds allowed per weapon in the art table with [member equip_reuse] on.
const SHARED_PER_WEAPON := 2
## A parked kill-view rig's own put-away builds with [member equip_reuse] on (they spill to the shared store beyond it).
const KILLVIEW_RIG_KEEPS := 1

## View models the kill view keeps parked with [member killview_cache] on (4 without).
const KILLVIEW_RIGS := 10

const VARS: Array[StringName] = [&"cl_scoreboard_reuse", &"cl_scoreboard_native", &"cl_killview_cache", &"cl_scope_prewarm", &"cl_drop_pool",
	&"cl_scope_release", &"cl_equip_reuse", &"cl_trail_share", &"cl_drop_warm", &"cl_threaded_reads", &"cl_scoreboard_warm",
	&"cl_killview_warm_all", &"cl_native_trails", &"cl_native_voice", &"cl_native_map_vis"]
const HELP: Array[String] = [
	"1 refills the scoreboard's drawn rows on a refresh; 0 builds every row again.",
	"1 ranks the scoreboard in gs-sim and prepares its snapshot shallow; 0 sorts and deep-copies in script.",
	"1 keeps a parked kill-view model per carried weapon and swaps to it; 0 re-equips one model (a build per new weapon).",
	"1 builds and draws the scope once at load; 0 builds it on the first scope.",
	"1 reuses parked weapon-drop bodies; 0 builds each drop as it lands.",
	"1 frees a put-away scope's lens picture and shares one lens environment; 0 keeps both per scope.",
	"1 hands put-away weapon builds between views (capped shared store); 0 frees them past each view's cache.",
	"1 shares the thrown-knife streak's material and glint, warmed at load; 0 builds them per knife.",
	"1 draws every weapon drop and pickup once ahead of the camera at load; 0 compiles them on the first drop.",
	"1 asks a map's surface photographs and bake of the loader threads early (gs-core 58); 0 reads them when the level build starts.",
	"1 draws the Tab board's rows once while it is hidden (after the load cover, and as the roster grows), so opening it refills them; 0 builds them on the first open.",
	"1 holds every weapon on the kill view under the load cover; 0 holds only the guns built there, the rest after the late views.",
	"1 samples and draws knife streaks, tracers and map trails in gs-sim (those made after the change); 0 runs their script loops.",
	"1 runs voice chat's codec, resample, gate and gain in gs-sim (streams opened after the change); 0 runs the script loops.",
	"1 decides a map's drawn chunks and props in gs-sim (maps loaded after the change); 0 walks them in script.",
]


## The shared store's cap for [member equip_reuse]: [constant SHARED_PER_WEAPON] a weapon in the art table on, unbounded (0) off.
static func apply_store_cap() -> void:
	# Loaded here, not named: a dedicated server never builds a view model and must not compile its 670 KB.
	var view_model: GDScript = load(VIEW_MODEL_SCRIPT)
	view_model.set(&"prewarm_keep_limit", AwWeaponArtTable.table().size() * SHARED_PER_WEAPON if equip_reuse else 0)  # perf-lint: allow dynamic_call once per setting change


## gs-net 33's pace_hold on the client's clock: the server's pace from a line over 10.5 s, kept across an in-session anchor, so a client behind a slow
## server stops flicking to 1.0 and snapping every 4-5 s. By name, not a floor: a shell below gs-net 33 (the
## pin is 33, requires.pins.json) has no pace_hold and follows the median of three windows.
static func apply_pace_hold(clock: Object) -> void:
	if clock != null and &"pace_hold" in clock:
		clock.set(&"pace_hold", preload("fc_frame_probe.gd").launch_value("cl_pace_hold") != "0")  # perf-lint: allow dynamic_call once, at link setup


## A kill-view rig's own cache size.
static func killview_rig_keeps() -> int:
	return KILLVIEW_RIG_KEEPS if equip_reuse else 6


## Sets each addon script's static [param switches] entry; an addon too old to ship the script or the switch is left alone.
static func _switch_addons(switches: Dictionary[String, StringName], on: bool) -> void:
	for path: String in switches:
		if ResourceLoader.exists(path):
			var script: GDScript = load(path)
			script.set(switches[path], on)  # perf-lint: allow dynamic_call once per setting change


static func value(key: StringName) -> bool:
	match key:
		&"cl_scoreboard_reuse":
			return scoreboard_reuse
		&"cl_scoreboard_native":
			return scoreboard_native
		&"cl_killview_cache":
			return killview_cache
		&"cl_scope_prewarm":
			return scope_prewarm
		&"cl_killview_warm_all":
			return killview_warm_all
		&"cl_drop_pool":
			return drop_pool
		&"cl_scope_release":
			return scope_release
		&"cl_equip_reuse":
			return equip_reuse
		&"cl_trail_share":
			return trail_share
		&"cl_native_trails":
			return native_trails
		&"cl_native_voice":
			return native_voice
		&"cl_native_map_vis":
			return native_map_vis
		&"cl_drop_warm":
			return drop_warm
		&"cl_threaded_reads":
			return _EarlyReads.enabled
		&"cl_scoreboard_warm":
			return scoreboard_warm
	return false


static func store(key: StringName, on: bool) -> void:
	match key:
		&"cl_scoreboard_reuse":
			scoreboard_reuse = on
		&"cl_scoreboard_native":
			scoreboard_native = on
		&"cl_killview_cache":
			killview_cache = on
		&"cl_scope_prewarm":
			scope_prewarm = on
		&"cl_killview_warm_all":
			killview_warm_all = on
		&"cl_drop_pool":
			drop_pool = on
		&"cl_scope_release":
			scope_release = on
		&"cl_equip_reuse":
			equip_reuse = on
		&"cl_trail_share":
			trail_share = on
		&"cl_native_trails":
			native_trails = on
		&"cl_native_voice":
			native_voice = on
		&"cl_native_map_vis":
			native_map_vis = on
		&"cl_drop_warm":
			drop_warm = on
		&"cl_threaded_reads":
			_EarlyReads.enabled = on
		&"cl_scoreboard_warm":
			scoreboard_warm = on


static func add_vars(local: GSConsoleLocal) -> void:
	for i in VARS.size():
		var key: StringName = VARS[i]
		local.add_var(key, HELP[i],
			func() -> Variant: return 1 if value(key) else 0,
			func(v: Variant) -> Variant:
				var text := str(v).strip_edges()
				if text != "0" and text != "1":
					return GSResult.fail(GSError.CODE_INVALID, "%s takes 0 or 1" % key)
				store(key, text == "1")
				return GSResult.success(1 if text == "1" else 0)
		)


## `cl_spare_apart 0` (launch argument; default on): the spare view's own build (a view model and its arms, 26 to 30 ms on staging) takes its frame alone,
## the first weapon stage following on the next, rather than both in one frame (the 99 ms hitch at 4 s of a bot match).
static func spare_apart() -> bool:
	return preload("fc_frame_probe.gd").launch_value("cl_spare_apart") != "0"


