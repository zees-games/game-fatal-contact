extends RefCounted

## The flashlight's config and binder for this game (the beam, the battery and the sounds are gs-flashlight's).

const GAME_ID := "game-fatal-contact"
## The wire bit the client holds for a few ticks to ask the server for a switch.
const BUTTON := GSWeaponCommand.BUTTON_USER_1
## Seconds the bit is held (3 ticks at 66): long enough that one lost command does not lose the press.
const HOLD_SEC := 0.045

## [constant HOLD_SEC] in ticks at [param tick_rate].
static func hold_ticks(tick_rate: int) -> int:
	return maxi(1, ceili(HOLD_SEC * float(tick_rate) - 0.001))


## The cone and its fade. gs-flashlight's 36 degrees at 0.55 ended in a ring on a near wall (footage 20:27, 21:12);
## a wider cone that has given up most of its light well inside its rim has no edge to see.
const BEAM_ANGLE := 48.0
const BEAM_FADE := 0.3

## Set once, on the light at your own eye. Your first-person shadow copy is on its own layer and throws no shadow in it.
## Nor does it light your hands and gun: this close to it, a grey receiver went from 148 to 196 of 255.
static func setup_eye_beam(beam: Light3D, shadow_layer: int, light_mask: int) -> void:
	beam.shadow_caster_mask = 0xFFFFFFFF & ~(1 << (shadow_layer - 1))
	beam.light_cull_mask = light_mask


## A config with this game's defaults: F switches it, a beam without an edge, and it starts off on the lit maps.
static func make_config() -> GSFlashlightConfig:
	var cfg := GSFlashlightConfig.new()
	cfg.key = "F"
	cfg.angle = BEAM_ANGLE
	cfg.angle_attenuation = BEAM_FADE
	return cfg


## `fc_flashlight_<field>` cvars, `cfg/game/game-fatal-contact/flashlight/game.yml`, and a workbench set.
static func make_binder(cfg: GSFlashlightConfig) -> GSGameConfigBinder:
	var b := GSGameConfigBinder.create(cfg, GAME_ID, "fc_flashlight")
	b.profile_kind = "flashlight"
	return b


## Whether a player begins the map with the light on, from the map's id and its ambient.
# hot-script: rules asked once per spawn, never per tick
static func starts_on(cfg: GSFlashlightConfig, map_id: String, ambient: float = 1.0) -> bool:
	return cfg.enabled and GSFlashlightRules.start_on(cfg, map_id, ambient)
