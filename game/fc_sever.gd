extends RefCounted
## Which parts of a body a death takes off, asked of gs-sim's [code]GSSimSever[/code] once a death on the server: only
## the part the killing hit landed on, and only for a weapon with the power for it (`fc_break_power`). The answer rides
## the KILL on the death, so no client picks a limb.

const FcContent := preload("fc_content.gd")
const FcPlayer := preload("fc_player.gd")
const FcTunables := preload("fc_player_tunables.gd")

static var _native: Object = null
static var _told := false


## The parts as bits (gs-player-char's `GSPlayerBodyBreak.PART_OF_ROLE`), 0 for none.
static func parts(game: Object, damage: GSDamage, def: Object) -> int:
	var victim: FcPlayer = game.player_for(damage.victim)
	if victim == null or not _ready_native():
		return 0
	var state := victim.controller.state
	# A shot traced in script stands its targets where the shooter saw them until it is done.
	var feet: Vector3 = victim.global_position if game._unlag_moved.has(damage.victim) else state.position
	var tune := victim.controller.tunables
	var body := PackedFloat64Array([feet.x, feet.y, feet.z, state.crouch_fraction, state.yaw, FcTunables.body_scale(),
		FcTunables.crouch_zone_ratio(tune.stand_height, tune.crouch_height)])
	var blast := damage.type != null and damage.type.id == FcContent.DAMAGE_BLAST
	var gun := PackedFloat64Array([GSPlayerDeathReactions.weapon_power(def), 0.0, 1.0, 0.0, float(damage.critical), float(blast), 1.0])
	var tuning := def.get(&"tuning") as GSWeaponBallistics if def != null else null
	if tuning != null:
		gun[1] = tuning.falloff_start
		gun[2] = tuning.falloff_min
		gun[3] = tuning.max_range
		gun[6] = tuning.pellets
	var rules: GSPlayerBreakRules = game.break_rules()
	var shot: GSShot = game.resolving_shot(damage.attacker)
	var shown: PackedFloat64Array = game._rust_tick.guns.shots.shown_to(damage.attacker) if shot != null else PackedFloat64Array()
	return maxi(int(_native.parts(damage, shot, shown, body, gun, PackedFloat64Array([rules.mode, rules.limbs,
		float(rules.criticals_only), rules.min_power, rules.blast_damage, rules.pellet_share]))), 0)


static func _ready_native() -> bool:
	if _native == null and GSSim.has(&"sever"):
		_native = ClassDB.instantiate(&"GSSimSever")
	if _native == null and not _told:
		_told = true
		var said := "Fatal Contact: this GameSpice Sim library has no GSSimSever, so no body part comes off. Update gs_sim."
		# A library that is there but too old is a fault; no library at all (CI, a plain web build) is a supported run.
		if GSSim.loaded().is_empty():
			GSLog.info("arena", said)
		else:
			push_error(said)
	return _native != null
