extends RefCounted
## The bots' contact build in gs-sim ([code]GSSimBotContacts[/code]): every player's record, contact table row and weapon in hand in one
## call a tick. GSSimFcBotTick runs it and fills the members here; the table and the weapons stay resident between ticks.

const CHANNEL := "fc.bots"
const FcPlayer := preload("fc_player.gd")

## Ticks whose contacts gs-sim built, whose table it filled and whose weapons in hand it wrote, for the suites.
static var built: int = 0
static var tabled: int = 0
static var armed: int = 0
## Ticks whose table was resident, rows gs-sim kept and rows it worked out, and weapon rows kept from last tick, for the suites.
static var resident_ticks: int = 0
static var resident_kept: int = 0
static var resident_wrote: int = 0
static var arm_rows_kept: int = 0
## Bots whose views gs-sim set up, for the suites.
static var setup_bots: int = 0
## Ticks whose tier rows gs-sim read, for the suites.
static var tiers_read: int = 0
## The think tiers' rows of the last tick that had them.
static var tier_eyes := PackedVector3Array()
static var tier_looks := PackedVector3Array()
static var tier_ids := PackedInt32Array()
static var tier_at := PackedVector3Array()

var _sim: Object = null
var _tried: bool = false
var _table: GSBotContactTable = null
## The tick the table was filled on and its ids.
var _tabled_tick: int = -1
var _tabled_ids := PackedInt64Array()
## The gather's players as last handed (rebuilt only when the list changes): the world's instance id (the world holds this
## object, so not the world itself), the list, a plain copy for gs-sim, the contacts, the players by id and the ids.
var _g_world: int = 0
var _g_players: Array[FcPlayer] = []
var _g_list: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
var _g_contacts: Array = []  # perf-lint: allow untyped_array gs-sim takes a plain VarArray; a typed array fails the call (error 1337, gate 1127)
var _g_by_player: Dictionary[int, FcPlayer] = {}
var _g_ids := PackedInt64Array()
## Whether the last build's weapons in hand were gs-sim's, so what it remembers writing is what the contacts hold.
var _arms_fresh: bool = false


## gs-sim's contact build, or null (no library).
func sim() -> Object:
	if not _tried:
		_tried = true
		if GSSim.has(&"contacts"):
			_sim = ClassDB.instantiate(&"GSSimBotContacts")
			_sim.gather_stock(FcPlayer, GSFpsState, GSWeaponArsenal)
		else:
			GSLog.warn(CHANNEL, "bot contacts: this gs-sim has no GSSimBotContacts; bots see nobody")
	return _sim
