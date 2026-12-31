extends GSNetInput

const FcNetCommand := preload("fc_net_command.gd")
const FcWeaponCommand := preload("fc_weapon_command.gd")
const FcPlayer := preload("fc_player.gd")
const FcContent := preload("fc_content.gd")

## One tick of a player's intent, on the wire.
##
## [b]This is the only thing a client is allowed to send about itself.[/b] Clients
## send inputs, never state — a client that could send a position could send any
## position, and gs-net's whole security model rests on the distinction.
##
## Fatal Contact player has two commands, because two addons that do not know about each
## other each define one: [GSFpsCommand] for movement and [GSWeaponCommand] for
## the weapon. Both already know how to write themselves through a duck-typed
## [code]Variant[/code] writer, for the same reason [GSFpsNetSync] never mentions
## [code]GSNetVar[/code] — an addon that named a gs-net class would fail to parse
## without gs-net installed. Composing them here costs nothing and keeps the
## quantisation decisions in the addon that owns them.
##
## [b]The view angles travel once, not twice.[/b] [GSWeaponCommand] carries its own
## yaw and pitch, and sending them again would be 21 wasted bits per tick — and worse
## than wasted: two copies can disagree, and then the shot leaves at an angle the
## player was not looking along. [FcPlayer.simulate_tick] already overwrites the
## combat command's angles from the simulated movement state, so the movement
## command's copy is the only one that was ever read.

## Movement: the move vector, the view angles, jump and crouch.
var move: GSFpsCommand = GSFpsCommand.new()

## Weapons: the selected slot, attack, reload, and the rest of the buttons.
var fire: GSWeaponCommand = FcWeaponCommand.new()

## How far behind this command's tick the client was drawing everybody else, in quarter ticks: the tick a shot fired on this command was aimed at, as the server rewinds to it
## for lag compensation (`FcGame._rewind_to`). Sent only when a button is down -- a command that cannot fire costs one bit for it -- and capped by the server, never
## trusted: [constant MAX_VIEW_LAG_Q] here, and the combat config's rewind limit there.
var view_lag_q: int = -1

## Send [member view_lag_q] on every command, not only a firing one: while players are solid
## the server rewinds the others to it for this command's movement too. Not on the wire.
var lag_always: bool = false

## 1023 quarter ticks: four seconds at 64 ticks and two at 128, past any rewind limit.
##
## It was 255 in 8 bits, commented as "just under four seconds" -- which is 255 TICKS.
## In quarter ticks it is 64 ticks, one second at 64 and half a second at 128, so on a
## 128-tick server the wire clamped a 300-400 ms player below the rewind limit that was
## meant to compensate them, whatever `fc_max_unlag_ms` said.
const MAX_VIEW_LAG_Q := 1023
const VIEW_LAG_BITS := 10

## The snapshot ticks the client drew the others between at the view tick, as this command's tick
## less [member view_back] and that plus [member view_span]; -1 for none. Sent with the lag (while
## players are solid, and on a firing command), so the server rewinds between the same two samples,
## a lost one included.
##
## [b]Why a shot needs it[/b]. The client draws the others as a blend of two snapshots
## two ticks apart; the server's ring has every tick. At a strafe reversal the blend cuts the
## corner the ring keeps, by up to 12 cm in headless_hitreg_chaos, and torso-edge shots aimed at
## the drawn body missed (pistol at 60 ms, minigun at 30 ms, with a two-snapshot buffer).
var view_back: int = -1
var view_span: int = 0
const VIEW_BACK_BITS := 7
const VIEW_SPAN_BITS := 5

## Per target, on a firing command: `[net_id, back, span]` for each remote player the client drew between two samples of its OWN other than [member view_back]'s pair, or ahead of its newest (extrapolating): ticks back from this command's tick, and on to the newer. Empty for none.
## Why the shared pair is not enough: in a full room the relevance rings (FcNetAoi) send a player 30 m out every fourth snapshot (every second inside the aim cone), a lost snapshot doubles that, and the client blends that player across its own samples 8 to 16 ticks apart or runs it ahead of the newest,
## while [member view_back] names the room's pair two ticks apart: the server stood the far body up to a third of a metre off the one drawn (headless_hitreg_far; the owner's 46.8 m Marksman miss at 7:35.2). With the target's own pair the server blends, or runs ahead, as the client drew it (`FcNetBridge.shot_feet`). An entry may carry three more, `[..., x, y, z]` in millimetres: the resume ease the body was drawn off its samples by (GSNetInterpolator._ease_resume), judged by `sv_shot_ease_max`.
var view_targets: Array = []
## Millimetres to the metre for a view target's ease.
const EASE_PER_M := 1000.0

## Bits each of yaw and pitch take again on a firing command, after [GSFpsCommand]'s 12 and 9 (0.088 and 0.35 degree steps).
## The client predicts its shot along the angles it sampled and draws the spark there; the server traced the coarse ones, up to
## 0.18 degrees lower or higher: 18 cm at 60 m, off a scoped torso's edge or a head. 16 bits are 0.0055 and 0.0027 degrees (3 mm at 60 m),
## 32 bits only on a tick the trigger is down. Movement keeps the coarse angles on every other tick (nightly dot-player-9).
const AIM_BITS := 16

## On a firing command: the weapon the client fired with ([method FcContent.weapon_index], 0 for none or mid-switch), so a server whose copy of a switch
## runs a tick or more behind (a slot request on a lost or repeated command) settles that weapon in hand before judging the shot
## (`FcPlayer` `fire_weapon`, `GSWeaponArsenal.settle_in_hand`) instead of refusing it as "Switching." or firing another gun. Six bits, only with the attack button.
var weapon: int = 0


## The native input codec supplies movement, weapon, reticle, lag and target fields.
func _wire_layout() -> PackedFloat64Array:
	return stock_layout()


func _wire_names() -> PackedStringArray:
	return stock_names()


## Clamps what a client could exaggerate.
##
## [b]Not optional, and not redundant with quantisation.[/b] Quantisation bounds each
## field on its own; it cannot bound the relationship between them. A move vector of
## (1, 1) is two legal components and a length of 1.41, which is 41% more speed than
## anyone else — the length is clamped too. gs-sim does it for every command a peer sends without asking here
## ([code]fc_command.rs[/code]); this is for one command a caller sanitises itself.
func _sanitise() -> void:
	native().sanitise(self)


## [member view_targets] in absolute ticks: `{net_id: [Vector2i(older, newer), ease]}`, measured from this command's own tick; ease in metres, zero for none.
func view_target_pairs() -> Dictionary:
	return native().pairs(view_targets, tick)


static var _native: Object = null

## The one [code]GSSimFcNetInput[/code] every net and command shares: it keeps no state.
static func native() -> Object:
	if _native == null:
		_native = ClassDB.instantiate(&"GSSimFcNetInput")
	return _native


## The view lag in ticks, or -1 for none sent.
func view_lag_ticks() -> float:
	return float(view_lag_q) * 0.25 if view_lag_q >= 0 else -1.0


## Whether two inputs are identical, so a held-still player costs less.
func _equals(other: GSNetInput) -> bool:
	var them := other as FcNetCommand

	if them == null:
		return false

	return move.equals(them.move) and fire.equals(them.fire) and view_lag_q == them.view_lag_q \
		and view_back == them.view_back and view_span == them.view_span and view_targets == them.view_targets \
		and weapon == them.weapon


## Bits one command costs, before gs-net's own framing.
static func estimated_bits() -> int:
	return GSFpsCommand.estimated_bits() + 4 + GSWeaponCommand.BUTTON_BITS + 1


func describe() -> Dictionary:
	return {
		"tick": tick,
		"move": move.describe(),
		"fire": fire.describe(),
		"view_lag_ticks": view_lag_ticks(),
		"view_bracket": [view_back, view_span],
		"view_targets": view_targets,
		"weapon": weapon,
	}

