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
## gs-sim's bot tick (FcBotThreads), which took the state over.
static var taker: Object = null


## The state [member held] has for this bot back in these fields, and none held.
# native-twin: GSSimFcBotTick.take_back
func take_back() -> void:
	taker.take_back(self)
