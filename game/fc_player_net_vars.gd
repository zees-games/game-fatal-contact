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

## The owner's own movement exactly: position, velocity and crouch as float32, to the
## owning client alone (a [code]PACKED_FLOAT32[/code] of [constant EXACT_FLOATS]).
##
## [b]Why the quantised copy above is not enough to rewind from[/b]. A predicting
## client rewinds to the snapshot and replays its unacknowledged commands, and the replay only
## lands where the server did if it starts where the server was. `net_position` is a 1 cm grid
## and `net_velocity` 5 cm/s steps, and the motor is not smooth in either near a wall, a step
## or the floor's skin: half a centimetre is the difference between touching a wall and not,
## standing on a tread and walking into its face, grounded and falling for a tick. Replaying
## from the quantised state diverged on 594 of 994 rewinds round dm_atrium in a headless probe
## (1 of 994 from the exact one), so nearly every snapshot was replayed and corrected and the
## next replay started from a quantised state again. dm_box hid it: running flat in the open
## touches nothing. Finer quantisation only shrinks it (20 of 994 at a quarter of a millimetre),
## because the slack the match is judged with shrinks with it.
##
## Owner-only, because nobody else rewinds this player: observers interpolate the quantised
## copy as before. A [code]PackedFloat32Array[/code] so the match is exact (gs-net compares a
## custom property after a round trip), and declared here rather than in gs-player-controller
## so the declaration comes from the pack on both ends, whatever addon the client's shell has.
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

## The weapon in hand, as `FcContent.weapon_index`. Everybody's.
##
## [b]`net_slot` cannot say this, and could while there were four weapons.[/b] A slot is
## where a weapon is carried, and the pack puts nine primaries in slot 3; a watcher told
## "slot 3" knows somebody is holding a rifle-shaped thing and not which one to draw. Five
## bits, and nothing on a tick it did not change.
var net_weapon: int = 0

## Everything carried, one bit per weapon (`FcContent.carry_mask`). OWNER ONLY.
##
## What fills a connected client's own arsenal, which nothing did. Owner-only for the
## ammunition's reason: what somebody else is carrying in the slots they are not holding
## is information an opponent should not have.
var net_carry: int = 0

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

## `FcPlayer.beacon`. Everybody's.
var net_beacon: bool = false
## Spawn-protection bubble on this player (see FcPlayer.protected_view). Everybody.
var net_protected: bool = false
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

	# [b]Per-player state rather than an event, and that is what makes both of these
	# survive what an event does not.[/b] A client that joins after the admin typed
	# `beacon`, a snapshot lost on the way, a map change: each is a baseline the next
	# snapshot corrects, where an event sent once is simply missed. Two bits, and nothing
	# at all on a tick where neither changed.
	#
	# The blind goes to its owner alone. Nobody else's screen changes, and an opponent who
	# received it would know the moment somebody could not see them — the same reason the
	# ammunition above is the owner's.
	replicate(&"net_blind", GSNetVar.Type.BOOL).to_owner_only()
	replicate(&"net_challenge", GSNetVar.Type.UINT).bits(7).to_owner_only()
	# Server-driven: achievement progress, which the owner's simulation never computes.
	replicate(&"net_challenge_value", GSNetVar.Type.UINT).bits(16).to_owner_only().server_driven()
	replicate(&"net_beacon", GSNetVar.Type.BOOL)
	replicate(&"net_flashlight", GSNetVar.Type.BOOL)
	replicate(&"net_protected", GSNetVar.Type.BOOL)

	replicate(&"net_weapon", GSNetVar.Type.UINT).bits(FcContent.WEAPON_INDEX_BITS)
	replicate(&"net_carry", GSNetVar.Type.UINT).bits(FcContent.carry_bits()).to_owner_only()
	# Appended last, so every var above keeps its place. VARINT: a balance has no ceiling here.
	replicate(&"net_app_points_on", GSNetVar.Type.BOOL).to_owner_only().server_driven()
	replicate(&"net_app_points", GSNetVar.Type.VARINT).to_owner_only().server_driven()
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
	var weapons := {&"net_weapon": true, &"net_carry": true}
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
