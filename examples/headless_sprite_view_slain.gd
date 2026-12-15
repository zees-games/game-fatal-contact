extends GSGameCheckSuite
## The flat first-person weapon sprite (cl_weapon_sprites) is not drawn once its owner is dead: with --slain the gun still hung in the view of a player at 0 health.
## Run: [code]godot --headless --path . res://examples/headless_sprite_view_slain.tscn[/code]

const FcSpriteWeapon := preload("../game/fc_sprite_weapon.gd")


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("game-fatal-contact: no first-person weapon sprite while dead")
	var s = FcSpriteWeapon.make(FcSpriteWeapon.Mode.VIEW)
	add_child(s)
	s.texture = ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGBA8))
	s.set_alive(true)
	_check(s.visible, "an alive player's sprite with a texture is drawn")
	s.set_alive(false)
	_check(not s.visible, "a dead player's sprite is not drawn")
	s.set_alive(true)
	_check(s.visible, "it is drawn again on respawn")
	s.texture = null
	s.set_alive(true)
	_check(not s.visible, "no texture, nothing to draw")
	_report_sections(1, 1, 1, 4)
