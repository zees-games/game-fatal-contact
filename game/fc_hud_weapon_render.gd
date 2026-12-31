extends GSSimFcWeaponRender

## The weapon pictures of the horizontal loadout row: each carried weapon's own textured model, lit, side-on with the muzzle to the
## right, rendered once (`UPDATE_ONCE`) into a small transparent viewport that renders nothing afterwards. With no display, no model
## of its own or before the render is done, [method texture] is null and the row draws the sprite.

const FcModern := preload("fc_modern.gd")
## The aspect of the row's picture well, at about twice the largest it is drawn.
const RENDER := Vector2i(384, 160)
## Frames after a build before its picture is handed out.
const SETTLE_FRAMES := 2

## model path -> its SubViewport, or null for one that keeps its sprite; and the frame each was built in.
var _views: Dictionary[String, SubViewport] = {}
var _built_at: Dictionary[String, int] = {}
var _built_frame := -1
