extends RefCounted
## Makes a net's [code]GSSimFcNetApply[/code]: a snapshot copied back onto its player ([method FcPlayerNet._net_state_applied]).
## What it is handed runs on a change only: a weapon, a fitting, a fire mode or the carried set.

const FcContent := preload("fc_content.gd")

static func make() -> Object:
	var out: Object = ClassDB.instantiate(&"GSSimFcNetApply")
	out.setup(GSWeaponNetSync.push, GSWeaponNetSync.fire_mode_will_change, GSWeaponNetSync.correct_fire_mode,
		FcContent.apply_carry_memo, float(AwWeaponNet.CHARGE_MAX))
	return out
