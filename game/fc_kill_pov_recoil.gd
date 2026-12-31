extends RefCounted

## The killer's recoil in a killcam, shot by shot: every round the recorded fire count moved by kicks the replay camera as it kicked the killer's, climbing along a burst and settling once the trigger was let go.
## The recorded look is the killer's aim, which carries none of the live camera's recoil, so without this a killcam showed a still crosshair under a full-auto burst. A frame can see several rounds, and a mirrored killer records no kick,
## so the pattern is rebuilt from the weapon's own tuning with the server's sv_recoil_* rules, the same function the bullets followed.

const KillPov := preload("fc_kill_pov.gd")

## cl_killcam_recoil: how far the killer's recoil turns the killcam view; 0 holds it still, 1 as they saw it.
static var scale: float = 1.0

## The most rounds one frame may replay (a hitch, or a wrapped counter, is not a 4000-round burst).
const MAX_SHOTS := 8

## The server's recoil rules, or null for the weapon's flat kick.
var rules: GSWeaponRecoilRules = null
var catalogue: GSWeaponCatalogue = null
var tick_rate := 64

var _recoil := GSWeaponRecoil.new()
var _state := {}
var _id := &""
var _seq := -1.0
var _clock := 0.0
## Told of each other weapon the replay shows.
var on_weapon := Callable()


var _outcome_type: Script = GSWeaponOutcome
var _context_type: Script = GSWeaponContext
var _shot_kind := GSWeaponOutcome.KIND_SHOT

## Adds one round's kick to the camera's share. gs-sim's frame settles it and turns the replay camera by all of it times
## [member scale], so the replayed crosshair is where the killer's bullets went.
func kick(outcome: GSWeaponOutcome) -> void:
	_recoil.kick_outcome(outcome)


func offset() -> Vector2:
	return _recoil.offset()


func clear() -> void:
	_recoil = GSWeaponRecoil.new()
	_state.clear()
	_id = &""
	_seq = -1.0
	_clock = 0.0
