extends Sprite3D

const FcWeaponIcons := preload("fc_weapon_icons.gd")

## A weapon sprite drawn as a flat model: the optional view model (under the camera) or a held
## sprite (on a hand). Pixel art is 2D side-on, so this is a look, not a replacement for the models.

enum Mode { VIEW, HELD }

var mode: Mode = Mode.VIEW
## The weapon and sprite style drawn; gs-sim compares them each frame and calls [method show_weapon] on a change.
var _shown_id: StringName = &""
var _shown_style: Variant = null


static func make(p_mode: Mode) -> Variant:
	var s = new()
	s.mode = p_mode
	s.name = "SpriteWeapon"
	s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	s.shaded = false
	s.double_sided = true
	s.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	s.no_depth_test = p_mode == Mode.VIEW
	s.render_priority = 10 if p_mode == Mode.VIEW else 0
	if p_mode == Mode.VIEW:
		s.position = Vector3(0.24, -0.2, -0.55)
		s.rotation_degrees = Vector3(0.0, -8.0, 0.0)
	else:
		s.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		s.position = Vector3(0.0, 0.0, 0.0)
	return s


## Hides the sprite while its owner is dead (a ghost gun after death), shows it again alive when it has a texture.
func set_alive(alive: bool) -> void:
	visible = alive and texture != null


## Draws weapon [param id]; hidden when the set has no sprite for it.
func show_weapon(id: StringName) -> void:
	if _shown_style != null and id == _shown_id and FcWeaponIcons.shared.style == _shown_style:
		return
	_shown_id = id
	_shown_style = FcWeaponIcons.shared.style
	var tex: Texture2D = FcWeaponIcons.shared.icon_set().texture_for(id)
	texture = tex
	visible = tex != null
	if tex != null:
		# A 40 px sprite is about 0.5 m in the hand view and 0.8 m held.
		pixel_size = (0.5 if mode == Mode.VIEW else 0.8) / maxf(tex.get_size().x, 1.0)
