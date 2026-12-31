extends RefCounted

## The firing hand closed on the handle it holds: the palm stood off by the handle's own half width and each finger bent to come round its front and
## lie on its far face. One pose fitted every gun before, so on a wide grip the palm and the fingertips sank into it and only pale ovals showed.
## Levers are static; the width is fc-weapons' own measure of the mesh (level 74), so a new gun needs no row here.

const FcPaths := preload("fc_paths.gd")

## The bare kinds a handle is held in, each with its fitted twin's name.
const FITTED: Dictionary[StringName, StringName] = {
	&"rifle": &"rifle@fit", &"rifle_grip": &"rifle_grip@fit", &"shotgun": &"shotgun@fit", &"launcher": &"launcher@fit",
	&"launcher_tube": &"launcher_tube@fit", &"foregrip_rifle": &"foregrip_rifle@fit",
	&"pistol": &"pistol@fit", &"foregrip_sidearm": &"foregrip_sidearm@fit", &"sniper": &"sniper@fit",
	&"grenade": &"grenade@fit",
}
## The hand's segment lengths past each knuckle (GSViewHand.SEGMENTS), metres.
const SEGMENTS: Dictionary[StringName, Vector2] = {&"middle": Vector2(0.046, 0.029), &"ring": Vector2(0.043, 0.027), &"pinky": Vector2(0.034, 0.021)}
const INDEX := Vector3(0.042, 0.025, 0.021)
## A grenade's body is round and wider than any handle, so its fingers follow the circle: each one's knuckle (metres up the hand) and segments.
const ROUND: Dictionary[StringName, Array] = {&"index": [0.088, INDEX], &"middle": [0.092, Vector3(0.046, 0.029, 0.022)],
	&"ring": [0.088, Vector3(0.043, 0.027, 0.021)], &"pinky": [0.078, Vector3(0.034, 0.021, 0.018)]}

## Fits the hand at all (0 keeps the kinds' own poses).
static var amount := 1.0
## The palm's surface in front of the wrist's plane, and half a gloved finger's thickness, metres.
static var palm := 0.014
static var finger := 0.011
## The half widths fitted, metres in the hand's size.
static var narrowest := 0.008
static var widest := 0.026
## A handle wider than this half width sits nearer the fingers, by [member wide_deeper] metres for each metre over it: a finger just long enough to
## cross a wide handle's front does not come back behind it, so held in the palm's middle the handle was outside the middle finger's loop.
static var wide_from := 0.018
static var wide_deeper := 1.0
## The knuckle's bend tried first and last, and the most the second joint folds, degrees. The knuckle bends as far as it can, so the finger lies
## against the handle's front: with the second joint favoured the long middle finger ran 3 cm ahead of a narrow grip before it folded back.
static var first_most := 80.0
static var first_least := 30.0
static var second_most := 112.0
## The trigger finger: its first joint's most bend, its second's (the third takes half of it), and how far past the gun's centre its tip goes.
static var trigger_first := 4.0
static var trigger_hook := 72.0
static var trigger_past := 0.018
## The grenade's hold: the hand upright round its body, the fingers passing its far side and coming back on the left where the eye sees them, the
## thumb on the near side. The stock pose is a ball in an open palm; round a real body it left only the fingertips poking through the paint.
static var round_hold := {&"fingers": Vector3(-0.5, 0.15, 0.85), &"palm": Vector3(-0.85, 0.0, -0.5), &"thumb": Vector3(26.0, 30.0, 18.0), &"spread": 3.0}
## The widest body fitted, metres of half width; how far up the hand its middle lies, and how far toward the thumb: with the middle level with the
## palm's, the hand closed round the fuse and the body hung out below it.
static var round_widest := 0.036
static var round_up := 0.076
static var round_thumbward := 0.02


static func _script() -> Script:
	return load(FcPaths.rebase("res://game/fc_grip_curl.gd"))


## The kind [param rig] closes into for a handle [param radius] metres (world) in half width held in [param kind]: its fitted twin, kept up to date.
static func fit(rig: GSPlayerViewArms, kind: StringName, radius: float) -> StringName:
	return GSSimViewFollow.grip_fit(_script(), rig, kind, radius)


## The trigger finger's bends: the first joint runs along the gun as far as [param curls] lets it and the other two hook across to the trigger, the
## tip [member trigger_past] beyond [param out], the gun's centre line in metres in front of the knuckle. Opened evenly instead, the finger lay
## straight past the trigger and pointed into the air from a guard with an open front.
static func trigger(curls: Vector3, out: float) -> Vector3:
	return GSSimViewFollow.grip_trigger(_script(), curls, out)


## The three joint bends (degrees) that put a finger of [param lengths] over a face [param out] metres in front of its knuckle.
static func curl(lengths: Vector2, out: float) -> Vector3:
	return GSSimViewFollow.grip_bend(_script(), lengths, out)


## The three joint bends (degrees) that lay a finger of [param lengths] from the knuckle [param up] the hand round a circle about [param centre]
## (up the hand, out of the palm) of radius [param reach]: each segment bends as far as it can without cutting it.
static func around(up: float, lengths: Vector3, centre: Vector2, reach: float) -> Vector3:
	return GSSimViewFollow.grip_around(up, lengths, centre, reach)


## The kind [param kind] was fitted from.
static func bare(kind: StringName) -> StringName:
	return GSSimViewFollow.grip_bare(_script(), kind)
