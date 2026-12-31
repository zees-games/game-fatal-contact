extends GSSimFcGadgets

## The game rules of the claymore, the guided launchers and the illumination round. Mines are tripped and missiles guided
## by gs-sim's `GSSimFlights` (the rows of [FcProjectiles]); this tells it which projectiles are which and who is locked
## on, and tells the clients. A gs-sim without it leaves mines inert and missiles straight.

const FcEvents := preload("fc_events.gd")
const FcKnifeEvents := preload("fc_knife_events.gd")

const MINE := &"claymore"
## The round that leaves a flare.
const ILLUM := &"illum_round"
## Launchers that take a lock: radians a second they turn, and the height of a top attack (0 flies straight).
const SEEKERS := {&"javelin": [1.6, 40.0], &"stinger": [2.6, 0.0]}
## The lock HUD's class.
const CLASS := &"GSSimSeeker"
const ARM_SECONDS := 2.0
## Half of a 60 degree arc.
const COS_HALF := 0.866
const RANGE := 5.0
## Feet to the body's middle.
const LIFT := 0.9
## A lock the server holds lasts this long, and is taken only for a shot fired this close to its mark.
const LOCK_SECONDS := 10.0
const COS_LAUNCH := 0.9
const LOCK_RANGE := 500.0
const FLARE_HEIGHT := 18.0
const FLARE_END_HEIGHT := 3.0
const FLARE_SECONDS := 25.0

## Something every client has to hear: the body of a MORE event, led by its [enum FcKnifeEvents.More]. The authority only.
signal said(body: PackedByteArray)

var game: Node = null

## gs-sim's rows, the ones [FcProjectiles] flies everything in.
var _native: Object = null


func attach(p_game: Node, projectiles: RefCounted) -> void:
	game = p_game
	_native = projectiles.get(&"flights")
	# An analytic map's script world holds no vehicles: the flights ask physics for them (gs-sim API 198).
	if _native.has_method(&"set_bodies"):
		_native.call(&"set_bodies", game)
	_native.call(&"mine_kind", MINE, ARM_SECONDS, COS_HALF, RANGE, LIFT)
	for kind: StringName in SEEKERS:
		var flight: Array = SEEKERS[kind]
		_native.call(&"seeker_kind", kind, float(flight[0]), float(flight[1]), COS_LAUNCH, LOCK_RANGE, LOCK_SECONDS)
	var _laid: int = projectiles.connect(&"launched", _on_launched)
	var _gone: int = projectiles.connect(&"detonated", _on_detonated)
