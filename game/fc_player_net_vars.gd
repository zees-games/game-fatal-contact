extends GSNetBehaviour

const FcContent := preload("fc_content.gd")

## A player's replicated properties and their declarations ([method _register_net_vars]), each sorted into a push group
## ([method _assign_state_groups]). The layer under [code]fc_player_net.gd[/code], which pulls them from the
## simulation and pushes them back; the declaration order here is the wire order, so a new property goes last.

# --- Movement, from GSFpsNetSync.state_specs() ---
var net_position: Vector3 = Vector3.ZERO
var net_velocity: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
var net_crouch: float = 0.0
var net_flags: int = 0
var net_modifiers: int = 0

## Slide, slide cooldown and wall-run timers in 1/7680 s, to the owner alone: above 66 Hz the coarse
## net_flags fields round a rewind half a code off ([method GSFpsNetSync.rewind_specs2], API 24).
var net_timers2: int = 0

## The owner's own movement exactly: position, velocity and crouch as float32 ([constant EXACT_FLOATS]), to the owning client
## alone. A replay from the quantised copy diverges beside walls, treads and the floor's skin; observers still interpolate it.
## Why, and why the pack declares it: docs/netcode.md, The owner rewinds from the exact state.
var net_exact: PackedFloat32Array = PackedFloat32Array()

const EXACT_FLOATS := GSFpsNetSync.EXACT_FLOATS

# --- Health from GSCombatNetSync, weapons from GSWeaponNetSync ---
var net_health: int = 0
var net_armour: int = 0
var net_alive: bool = false
var net_slot: int = 0
## The held weapon's selector mode, for everyone so a remote click can be heard.
var net_fire_mode: int = 0
## The held gun's attachments (`GSWeaponNetSync.fitting_specs`): everybody's, so a watcher sees the suppressor.
var net_fitted: int = 0
var net_magazine: int = 0
var net_reserve: int = 0

# --- fc-weapons' four, from AwWeaponNet.specs() ---
var net_fire_seq: int = 0
var net_fire_kind: int = 0
var net_reloading: bool = false
var net_switching: bool = false
var net_charge: int = 0

# --- Which weapon, and what is carried ---

## The weapon in hand, as `FcContent.weapon_index`. Everybody's. `net_slot` cannot say it: the pack carries nine primaries in
## slot 3, and a watcher must know which one to draw. FcContent.WEAPON_INDEX_BITS, nothing on a tick it did not change.
var net_weapon: int = 0

## Everything carried, one bit per weapon (`FcContent.carry_mask`), filling a connected client's own arsenal. OWNER ONLY: what
## somebody carries in the slots they are not holding is information an opponent should not have.
var net_carry: int = 0
## Carry word 1 (`FcContent.CARRY_WIRE_BITS` onward), owner only as [member net_carry].
var net_carry_hi: int = 0

# --- An administrator's marks, from FcModTools ---

## `FcPlayer.blinded`. Owner only: see [method _register_net_vars].
var net_blind: bool = false

## The challenge bar's achievement (+1, so 0 is none) and progress. The owner's alone: what a
## player is working towards is nobody else's business.
var net_challenge: int = 0
var net_challenge_value: int = 0

## The app's points for this player (`FcPlayer.app_points_on`, `app_points`), read by the server
## from the site's signed grant (fc_app_wiring.gd). The owner's alone, and server-driven: a client
## never has a balance of its own to predict, so the HUD shows only what the server read.
var net_app_points_on: bool = false
var net_app_points: int = 0
## [code]FcPlayer.chute_worn[/code]. Owner only.
var net_chute: bool = false

## `FcPlayer.beacon`. Everybody's.
var net_beacon: bool = false
## Spawn-protection bubble on this player (see FcPlayer.protected_view). Everybody.
var net_protected: bool = false
## Spawn protection on this player, bubble or not (see FcPlayer.invulnerable_view). Everybody.
var net_invulnerable: bool = false
## [member FcPlayer.flashlight], everybody's: each client draws the beam.
var net_flashlight: bool = false

## [member GSNetBehaviour.state_groups] bits: what [method _net_state_applied] pushes per group.
const GROUP_FPS := 0
const GROUP_COMBAT := 1
const GROUP_WEAPONS := 2
const GROUP_MISC := 3

## The declarations [member hold_subquantum] compares through, kept by [method _register_net_vars].
var _velocity_var: GSNetVar = null
var _yaw_var: GSNetVar = null
var _pitch_var: GSNetVar = null
var _fps_specs: Script = GSFpsNetSync
var _combat_specs: Script = GSCombatNetSync
var _pack_specs: Script = AwWeaponNet
var _weapon_specs: Script = GSWeaponNetSync
var _exact_floats: int = EXACT_FLOATS
