extends RefCounted

## The rocket launchers' server cvars (`sv_rocket_*`) and the Rocketjump warhead, on FC's side. fc-weapons (API level 27) owns the numbers and the maths: `AwRocketRules` holds the single-missile launcher's tube and blast and the Rocketjump's damage cut and launch.
## This file re-applies the cvars to the shared weapon and attachment catalogues when they change. What a blast does to its own shooter (the self-damage and the throw) is gs-sim's `fc_tick/rocket_jump.rs`, on the authority, before the shooter's next motor step; a client sees it through the snapshot correction, not predicted.
## [b]Everything is reached by path.[/b] FC's floor for fc-weapons is below 27 (it may not be above the shell's pin), so the classes are never named here: below 27 the files do not exist and every function is a no-op.

const MIN_LEVEL := 27

const RULES_PATH := "res://addons/fc_weapons/aw_rocket_rules.gd"

## The def param the warhead fits (`AwRocketJump.PARAM`), and the attachment's id.
const PARAM := &"rocketjump"
const ATTACHMENT := &"rocketjump"


static func supported() -> bool:
	return GSAddonApi.build_level("fc_weapons") >= MIN_LEVEL and ResourceLoader.exists(RULES_PATH)


## A fresh `AwRocketRules` at its defaults, or null below level 27.
static func make_rules() -> RefCounted:
	if not supported():
		return null
	return (load(RULES_PATH) as Script).new() as RefCounted


## Puts [param rules] on every launcher def in [param catalogue] and the Rocketjump's damage cut on its
## attachment in [param attachments]. Run on bind and on every `sv_rocket_*` change; a weapon already fitted
## in somebody's hands keeps the numbers it was fitted with until it is fitted again (a respawn).
static func apply_rules(rules: RefCounted, catalogue: GSWeaponCatalogue, attachments: GSWeaponAttachments) -> void:
	if rules == null:
		return

	if catalogue != null:
		for id in catalogue.ids():
			rules.call(&"apply", catalogue.get_def(id))

	if attachments != null:
		var warhead := attachments.get_attachment(ATTACHMENT)
		if warhead != null:
			var cut := float(rules.get(&"jump_damage_scale"))
			warhead.scale = {"damage": cut, "splash_damage": cut}
