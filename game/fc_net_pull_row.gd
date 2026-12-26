extends RefCounted
## A net's row in gs-sim ([code]track[/code]) and the weapon state it was last written from. The net holds it
## ([member FcPlayerNet._pull_row]); dropping it untracks, which every other writer of the pull's fields does.

const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")

var native: RefCounted
var handle := -1
var wire := PackedFloat64Array()
var arsenal: GSWeaponArsenal = null
var revision := -1
var slot := -1
var reloading := false
var switching := false
var fire_seq := 0
var fire_kind := 0
var charge := 0.0
var windup := 0.0
var weapon := PackedFloat64Array()
## What [method sync_rest] last wrote; [member flags] -1 before the first and after the script wrote the fields.
var flags := -1
var challenge := 0
var challenge_value := 0
var app_points := 0
var health := 0.0
var armour := 0.0
var identity: GSNetIdentity = null
var owner_peer := 0
var rest := PackedFloat64Array()


func _init(on: RefCounted, net: Object) -> void:
	native = on
	handle = on.track(net)
	weapon.resize(12)
	rest.resize(13)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and native != null:
		native.untrack(handle)


## Writes the weapon row when anything it is built from moved: [method GSWeaponArsenal.revision] covers the slot's
## def, magazine, fire mode and fitting and the ammo pools. Reads the arsenal's own fields: four calls a player a pull.
func sync(rig: AwWeaponRig, held_in: GSWeaponArsenal, wound: float) -> void:
	var a := rig.arsenal
	var rev: int = a._revision_box[0]
	var at := a._current
	var loading := a._reloading
	var changing := a._switch_done_tick >= 0
	if rev == revision and at == slot and loading == reloading and changing == switching and rig.fire_seq == fire_seq \
			and rig.fire_kind == fire_kind and rig.charge_shown == charge and wound == windup and a == arsenal:
		return
	revision = rev
	slot = at
	reloading = loading
	switching = changing
	fire_seq = rig.fire_seq
	fire_kind = rig.fire_kind
	charge = rig.charge_shown
	windup = wound
	# A player whose own arsenal is not his rig's has two revisions: written every pull.
	arsenal = a if held_in == a else null
	var s := a.current()
	var has := s != null
	weapon[0] = at
	weapon[1] = 1.0 if has else 0.0
	weapon[2] = s.fire_mode_index if has else 0
	weapon[3] = s.magazine if has else 0
	weapon[4] = a.ammo().count(s.def.ammo_type) if has else 0
	weapon[5] = fire_seq
	weapon[6] = fire_kind
	weapon[7] = charge
	weapon[8] = wound
	weapon[9] = FcNetPullWeapons.fitted_code(a, s)
	weapon[10] = 1.0 if loading else 0.0
	weapon[11] = 1.0 if changing else 0.0
	var def: GSWeaponDef = held_in.current_def() if held_in != null else null
	native.write_weapon(handle, weapon, def.id if def != null else &"")


## Writes the vitals, flags and points of [param net]'s player when one moved, as [code]_pull_rest[/code] writes them
## every pull; false for a player with no health, whose script leaves the vitals alone.
func sync_rest(net: Object) -> bool:
	var player: Object = net.player
	var body: GSHealth = player.health
	if body == null:
		return false
	var on: GSNetIdentity = net.identity
	var now := int(player.blinded) | int(player.app_points_on) << 1 | int(player.beacon) << 2 | int(player.flashlight) << 3 \
			| int(player.protected_view) << 4 | int(player.invulnerable_view) << 5 | int(body.alive) << 6 | int(player.chute_worn) << 7
	if now == flags and body.health == health and body.armour == armour and player.challenge == challenge \
			and player.challenge_value == challenge_value and player.app_points == app_points \
			and on == identity and on.owner_peer_id == owner_peer:
		return true
	challenge = player.challenge
	challenge_value = player.challenge_value
	app_points = player.app_points
	health = body.health
	armour = body.armour
	identity = on
	owner_peer = on.owner_peer_id
	rest[0] = now & 1
	rest[1] = challenge
	rest[2] = challenge_value
	rest[3] = now >> 1 & 1
	rest[4] = app_points
	rest[5] = now >> 2 & 1
	rest[6] = now >> 3 & 1
	rest[7] = now >> 4 & 1
	rest[8] = now >> 5 & 1
	rest[9] = health
	rest[10] = armour
	rest[11] = now >> 6 & 1
	rest[12] = 1.0 if owner_peer == 0 else 0.0
	# Not one of gs-sim's rest columns: without this a kept player's parachute never reaches its owner.
	net.net_chute = player.chute_worn
	flags = now if native.write_rest(handle, rest, on) else -1
	return flags >= 0
