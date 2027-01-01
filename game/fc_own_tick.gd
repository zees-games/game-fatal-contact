extends RefCounted
## One player's own tick, new and replayed, in one gs-sim call ([code]GSSimOwnTick[/code], gs-sim API 213): the weapon
## clocks a replay starts from, the view, the body tier, the movement command, the controller and all up to the weapon in
## hand. gs-sim calls the map's volumes, the hands, the muzzle and the rig by name. This only makes it.

const FcContent := preload("fc_content.gd")
const FcFrameProbe := preload("fc_frame_probe.gd")
const FcNativeVitals := preload("fc_native_vitals.gd")
const FcPlayerTunables := preload("fc_player_tunables.gd")
const FcWeaponCensus := preload("fc_weapon_census.gd")

## A player whose script overrides one of these ticks through its own functions, so the override runs.
const HOOKS: PackedStringArray = ["simulate_tick", "tick_pre", "body_delta", "tick_post_head", "_post_head", "_post_tail",
	"fit_hitboxes_to_crouch", "tick_idle_row", "tick_weapons"]

## gs-sim's [code]GSSimOwnTick[/code]. The game needs it: there is no script tick behind it.
static var native: Object = setup()


static func setup() -> Object:
	if not (ClassDB.class_exists(&"GSSimOwnTick") and ClassDB.class_has_method(&"GSSimOwnTick", &"set_scripts")):
		push_error("gs-sim lacks GSSimOwnTick (API 213): no player can tick")
		return null
	var out: Object = ClassDB.instantiate(&"GSSimOwnTick")
	var here := (FcFrameProbe as Script).resource_path.get_base_dir()
	# Loaded when first asked, not preloaded: the player's script reaches this one.
	out.setup(func(player: Object) -> bool: return not GSNativeHooks.overridden(player, load(here.path_join("fc_player_sim.gd")), HOOKS, "own tick"),  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		func() -> GSWeaponOutcome: return GSWeaponOutcome.nothing("Dead."),
		FcContent.Roles,
		FcFrameProbe, FcNativeVitals, AwWeaponIds, Vector2i(AwWeaponIds.SLOT_SIDEARM, AwWeaponIds.SLOT_MELEE))
	out.set_scripts(FcPlayerTunables, FcWeaponCensus)
	return out
