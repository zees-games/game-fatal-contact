extends RefCounted
## The part of a bot's [code]FcBots.Mind[/code] a think leaves for the ticks after it: its period, the views a coast walks between, the commands
## it repeats and the recoil its view was turned by. gs-sim's table holds the same for the bots it plays (fc_bot_state.gd).

## The commands of the last tick the brain thought, repeated on the ticks it coasts (see [constant THINK_EVERY]).
var last_move: GSFpsCommand = null
var last_fire: GSWeaponCommand = null
## Whether the last think pulled the trigger (gs-sim's roster_bots lets it go on the next).
var trigger_down: bool = false
## The view the last think moved from and to, which the coast ticks walk along.
var view_from: Vector2 = Vector2.ZERO
var view_to: Vector2 = Vector2.ZERO
## The (yaw, pitch) degrees the last command was turned against recoil by; the brain steers from the view without it.
var recoil_comp: Vector2 = Vector2.ZERO
## Whether the last think left the bot free to coast.
var coasting: bool = false
## Ticks from the last think to the next (1 = every tick): `_every` far from enemies, or to its tier's next beat.
var every: int = 1
## The tick of the last think, so a think that follows a coast knows its brain turned for several ticks at once.
var last_think_tick: int = -1
## Minds taken back since start: a table that handed its bots over at another count hands them over again.
static var takes: int = 0
## The gs-sim table (FcBotState) holding [member last_think_tick], the coast's views, the last commands and
## [member recoil_comp] for this bot, by [member held_id]; those fields here are stale until [method take_back]. Null: they are true.
var held: Object = null
var held_id: int = -1


## The fields a table takes over, as GSSimBotTable.import_row reads them ([param may_coast] false: it thinks every tick).
func beat_state(may_coast: bool) -> PackedFloat64Array:
	var ticks := every if may_coast and coasting and last_move != null else 0
	var s := PackedFloat64Array()
	s.resize(17)
	s[0] = ticks
	s[1] = last_think_tick
	s[2] = view_from.x
	s[3] = view_from.y
	s[4] = view_to.x
	s[5] = view_to.y
	if last_move != null:
		s[6] = last_move.move.x
		s[7] = last_move.move.y
		s[8] = last_move.yaw
		s[9] = last_move.pitch
		s[10] = last_move.buttons
	if last_fire != null:
		s[11] = last_fire.slot
		s[12] = last_fire.buttons
		s[13] = last_fire.yaw
		s[14] = last_fire.pitch
	s[15] = recoil_comp.x
	s[16] = recoil_comp.y
	return s


## The state [member held] has for this bot back in these fields, and none held.
func take_back() -> void:
	var s: PackedFloat64Array = held.call(&"export_bot", held_id)  # perf-lint: allow dynamic_call only when a bot leaves gs-sim's table
	held = null
	takes += 1
	if s.size() != 17:
		return
	last_think_tick = int(s[1])
	view_from = Vector2(s[2], s[3])
	view_to = Vector2(s[4], s[5])
	recoil_comp = Vector2(s[15], s[16])
	if last_think_tick < 0:
		return
	if last_move == null:
		last_move = GSFpsCommand.new()
	if last_fire == null:
		last_fire = GSWeaponCommand.new()
	last_move.move = Vector2(s[6], s[7])
	last_move.yaw = s[8]
	last_move.pitch = s[9]
	last_move.buttons = int(s[10])
	last_fire.slot = int(s[11])
	last_fire.buttons = int(s[12])
	last_fire.yaw = s[13]
	last_fire.pitch = s[14]
