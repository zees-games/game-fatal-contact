extends GSWeaponCommand

## The weapon command with the offset of a scoped or optic reticle from the view's centre: an aimed shot goes where the
## swaying, recoiling reticle points. All of it is gs-sim's `GSSimShotAim` (API 226): it measures the offset off the view
## model, [FcNetCommand]'s wire carries it on a firing command, and prediction, server and offline aim the shot with it.

## (pitch, yaw) degrees added to the aim of this command's shot.
var reticle := Vector2.ZERO

## The farthest a shot leaves the view's centre, per axis, degrees: the wire's range, so no client aims further with it.
const RETICLE_MAX := 3.0
const RETICLE_BITS := 10

static var shot: Object = ClassDB.instantiate(&"GSSimShotAim")
