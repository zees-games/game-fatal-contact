@tool
extends "fc_player_walk_gate.gd"

## What a player body's native row is armed with (`crowd_arm`, `fc_player_rest_batch.gd`): writing a new value to any
## of these hands the body back to [method present].

## Whether gs-sim presents this body as a row.
var _row_armed := false
var controller: GSFpsController = null:
	set(value):
		controller = value
		if _row_armed:
			_row_drop()

## fc-weapons' rig over [member arsenal]: the bash, the view model, the shot effects
## and the replication counter. See [method _build_rig].
var weapons: AwWeaponRig = null:
	set(value):
		weapons = value
		if _row_armed:
			_row_drop()

## Somebody else's gun, in their hand. Client side, on every player but the local one.
var held: Node3D = null:  # an AwWorldModel, loaded when the body is built (a server never builds one)
	set(value):
		held = value
		if _row_armed:
			_row_drop()

## What a MIRROR knows of this player's weapon: written from the snapshot by
## `FcPlayerNet`, read by [method _present_held]. A simulated player — the authority's,
## an offline bot — is read off its own rig instead, and leaves these alone.
var mirrored: bool = false:
	set(value):
		if value == mirrored:
			return
		mirrored = value
		if _row_armed:
			_row_drop()
signal mirror_weapon_changed
var mirror_weapon: StringName = &"":
	set(value):
		if value == mirror_weapon:
			return
		mirror_weapon = value
		if _row_armed:
			_row_drop()
		mirror_weapon_changed.emit()
var mirror_fire_seq: int = 0:
	set(value):
		if value == mirror_fire_seq:
			return
		mirror_fire_seq = value
		if _row_armed:
			_row_drop()
var mirror_switching: bool = false:
	set(value):
		if value == mirror_switching:
			return
		mirror_switching = value
		if _row_armed:
			_row_drop()
var mirror_charge: float = 0.0:
	set(value):
		if value == mirror_charge:
			return
		mirror_charge = value
		if _row_armed:
			_row_drop()

## The knife throw's wind-up as the figure and the view model show it: 0 to 1 while winding, below 0 when not. Written
## by whoever knows it: the server's game for a player it simulates (gs-weapon's `charge_of`), the snapshot for a
## mirror (`net_charge`), the HUD's meter for the followed player on a client.
var windup: float = -1.0:
	set(value):
		if value == windup:
			return
		windup = value
		if _row_armed:
			_row_drop()
var mirror_reloading: bool = false:
	set(value):
		if value == mirror_reloading:
			return
		mirror_reloading = value
		if _row_armed:
			_row_drop()
var mirror_aiming: bool = false:
	set(value):
		if value == mirror_aiming:
			return
		mirror_aiming = value
		if _row_armed:
			_row_drop()

## The held gun's fitting as `net_fitted` carries it (`GSWeaponAttachments.encode`), 0 for none.
var mirror_fitted: int = 0:
	set(value):
		if value == mirror_fitted:
			return
		mirror_fitted = value
		if _row_armed:
			_row_drop()

## The fitting code [member held] last drew, and whether it had a suppressor on (-1: not drawn yet).
var _held_fitted: int = -1:
	set(value):
		if value == _held_fitted:
			return
		_held_fitted = value
		if _row_armed:
			_row_drop()
var health: GSHealth = null:
	set(value):
		health = value
		if _row_armed:
			_row_drop()

## Whether [method present] draws this body between its ticks: a player this machine simulates and
## somebody else watches -- an offline bot. Set by the client. An offline bot was drawn where its
## last tick left it and stood still on most frames at 144 Hz (`headless_feel`).
var interpolate_body: bool = false:
	set(value):
		if value == interpolate_body:
			return
		interpolate_body = value
		if _row_armed:
			_row_drop()

## What a remote player is drawn as. Null on the local player, who sees their own eyes.
var body_mesh: Node3D = null:
	set(value):
		body_mesh = value
		if _row_armed:
			_row_drop()

## The person drawn in [member body_mesh]: gs-player-char's people, the family's one style for
## players, bots and NPCs, coloured from [member avatar] by `FcAvatars.look_of`. Null on a
## server, and for the capsule a build without the people's art falls back to.
var figure: Node3D = null:  # a GSHumanoidFigure, loaded when the body is built (a server never builds one)
	set(value):
		figure = value
		if _row_armed:
			_row_drop()

## A remote body past [constant GSHumanoidFigure.DRAW_RANGE] from the eye: its figure is culled there, so
## what hangs off it (gun, held sprite, crest, spawn bubble) is hidden too rather than floating alone.
var beyond_figure: bool = false:
	set(value):
		if value == beyond_figure:
			return
		beyond_figure = value
		if _row_armed:
			_row_drop()


## Hands this body back to [method present]; the native half is `fc_player_rest_batch.gd`'s.
# hot-script: hook a game may override it: base stub. Per-tick work here: WRITE IT IN RUST.
func _row_drop() -> void:
	_row_armed = false
