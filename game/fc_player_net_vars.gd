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


## Declares every replicated property, in wire order, then sorts them into push groups.
func _register_net_vars() -> void:
	_register_movement_vars()
	_register_combat_vars()
	# The owner's exact movement, to rewind from (see [member net_exact]).
	# PACKED_FLOAT32 (gs_net 20): the same bits as the custom codec it replaced, a whole-array
	# flag then the floats, and gs-sim's snapshot codec reads them natively.
	replicate(&"net_exact", GSNetVar.Type.PACKED_FLOAT32).of_length(EXACT_FLOATS).to_owner_only()

	# Per-player state rather than events, so a late joiner, a lost snapshot or a map change is corrected by the next snapshot.
	# The blind goes to its owner alone: an opponent who got it would know when somebody could not see them.
	replicate(&"net_blind", GSNetVar.Type.BOOL).to_owner_only()
	replicate(&"net_challenge", GSNetVar.Type.UINT).bits(7).to_owner_only()
	# Server-driven: achievement progress, which the owner's simulation never computes.
	replicate(&"net_challenge_value", GSNetVar.Type.UINT).bits(16).to_owner_only().server_driven()
	replicate(&"net_beacon", GSNetVar.Type.BOOL)
	replicate(&"net_flashlight", GSNetVar.Type.BOOL)
	replicate(&"net_protected", GSNetVar.Type.BOOL)
	replicate(&"net_invulnerable", GSNetVar.Type.BOOL)

	replicate(&"net_weapon", GSNetVar.Type.UINT).bits(FcContent.WEAPON_INDEX_BITS)
	replicate(&"net_carry", GSNetVar.Type.UINT).bits(FcContent.CARRY_WIRE_BITS).to_owner_only()
	# Appended last, so every var above keeps its place. VARINT: a balance has no ceiling here.
	replicate(&"net_app_points_on", GSNetVar.Type.BOOL).to_owner_only().server_driven()
	replicate(&"net_app_points", GSNetVar.Type.VARINT).to_owner_only().server_driven()
	replicate(&"net_carry_hi", GSNetVar.Type.UINT).bits(FcContent.CARRY_WIRE_BITS).to_owner_only()
	replicate(&"net_chute", GSNetVar.Type.BOOL).to_owner_only().server_driven()
	replicate(&"net_aiming", GSNetVar.Type.BOOL)
	_assign_state_groups()


## Sorts every declaration into a push group for [member GSNetBehaviour.state_groups] (property exists from
## gs-net 4b016b1; an older gs-net has none and every hook does everything).
func _assign_state_groups() -> void:
	if not &"state_groups" in self:
		return
	var fps := {&"net_exact": true}
	for spec in GSFpsNetSync.state_specs() + GSFpsNetSync.rewind_specs2():
		fps[spec["property"]] = true
	var combat := {}
	for spec in GSCombatNetSync.specs():
		combat[spec["property"]] = true
	var weapons := {&"net_weapon": true, &"net_carry": true, &"net_carry_hi": true}
	for spec in AwWeaponNet.all_specs() + AwWeaponNet.charge_specs() + GSWeaponNetSync.fire_mode_specs(false) + GSWeaponNetSync.fitting_specs():
		weapons[spec["property"]] = true
	var groups := PackedByteArray()
	groups.resize(net_vars.size())
	for i in net_vars.size():
		var property := net_vars[i].property
		if fps.has(property):
			groups[i] = GROUP_FPS
		elif combat.has(property):
			groups[i] = GROUP_COMBAT
		elif weapons.has(property):
			groups[i] = GROUP_WEAPONS
		else:
			groups[i] = GROUP_MISC
	set(&"state_groups", groups)


## Movement from GSFpsNetSync.state_specs(), and the owner-only exact timers; keeps the three [member hold_subquantum] compares through.
func _register_movement_vars() -> void:
	for spec in GSFpsNetSync.state_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			declaration.interpolated()

		if spec["property"] == &"net_crouch":
			# GSNetVar's default quantisation range is -1..1 and the crouch fraction is 0..1, so half the codes
			# would encode a value the property cannot hold. Six bits over the real range is the ~1.5% the spec's
			# comment claims; over the default range it would be 3%.
			declaration.range_of(0.0, 1.0)

		match spec["property"]:
			&"net_velocity":
				_velocity_var = declaration
			&"net_yaw":
				_yaw_var = declaration
			&"net_pitch":
				_pitch_var = declaration

	# Owner-only exact slide / wall-run timers: GSFpsNetSync.pull writes and push prefers it when declared.
	for spec in GSFpsNetSync.rewind_specs2():
		replicate(spec["property"], GSNetVar.Type[spec["type"]]).bits(int(spec["bits"])).to_owner_only()


## Health, weapons and fc-weapons' fields, in one declaration order on both ends.
func _register_combat_vars() -> void:
	# The pack's `all_specs()` is gs-weapon's three plus its own four, and is the one call
	# its README asks a game to make: concatenating the halves by hand is how a game forgets
	# the second one and has weapons that are silent for everybody but their owner.
	for spec in GSCombatNetSync.specs() + AwWeaponNet.all_specs() + AwWeaponNet.charge_specs() + GSWeaponNetSync.fire_mode_specs(false) + GSWeaponNetSync.fitting_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		# Never true for any of these today, and read rather than assumed: a counter
		# interpolated is a shot that half happened.
		if bool(spec.get("interpolated", false)):
			declaration.interpolated()

		if bool(spec["owner_only"]):
			# Not a bandwidth optimisation: exact ammunition is information an
			# opponent should not have, and a modified client that had it would know
			# when to push. Data never sent cannot be read out of a client.
			declaration.to_owner_only()

		# Watcher-only picture: the owner draws its own rig, and comparing them made every
		# snapshot replay once the owner's shot counter drifted (reconcile-weapon-fields-1).
		if spec["property"] in [&"net_fire_seq", &"net_fire_kind", &"net_charge"]:
			declaration.server_driven()
