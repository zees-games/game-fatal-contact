extends RefCounted

## Fatal Contact's weapon pictures: weapon id (fc-weapons') to sprite tag; the rest is gs-ui's [GSWeaponIconStyle].

const TAGS := {
	&"battle_rifle": &"battle_rifle", &"beamer": &"energy_rifle", &"bullpup": &"bullpup",
	&"burst_rifle": &"assault_rifle", &"carbine": &"carbine", &"charge_rifle": &"energy_rifle",
	&"derringer": &"derringer", &"drum_shotgun": &"drum_shotgun", &"frag": &"grenade",
	&"hatchet": &"hatchet", &"knife": &"knife", &"launcher": &"launcher",
	&"machine_pistol": &"machine_pistol", &"mallet": &"hammer", &"marksman": &"marksman",
	&"minigun": &"lmg", &"pickaxe": &"pickaxe", &"pistol": &"pistol", &"revolver": &"revolver",
	&"rifle": &"rifle", &"shiv": &"dagger", &"shotgun": &"shotgun", &"smg": &"smg",
	&"sniper": &"sniper", &"spade": &"axe", &"sticky": &"sticky",
	&"flash": &"flashbang", &"smoke": &"grenade", &"incendiary": &"grenade",
	&"lmg": &"lmg",
}

## The Rail Rifle (model `energy_rifle`, a dark scoped long rifle) draws the stock `energy_rifle` sprite: gs-ui's own `charge_rifle`
## is an olive-and-gold bullpup, nothing like the gun in the hands (judge round 3).
const RAIL_TAG := &"energy_rifle"

const FcModern := preload("fc_modern.gd")

## The one instance the client, HUD and tests share.
static var shared: GSWeaponIconStyle = _make()


## The scoped bolt-actions' own sprites (gs-ui 31): below it the stock tags drew a green modern sniper over the wooden
## rifle in the hands and a wood-furniture rifle over the grey marksman (fc-sniper-hud-icon-mismatch).
const BOLT_TAGS := {&"sniper": &"scoped_bolt", &"marksman": &"scoped_bolt_steel"}
const BOLT_TAGS_LEVEL := 31

## Sprites gs-ui 40 added; below it the two launchers fall to their silhouettes and smoke keeps the frag sprite.
const NEW_TAGS := {&"grenade_launcher": &"grenade_launcher", &"quad_launcher": &"quad_launcher", &"smoke": &"smoke_grenade"}
const NEW_TAGS_LEVEL := 40


static func _make() -> GSWeaponIconStyle:
	var s := GSWeaponIconStyle.new()
	var level: int = GSAddonApi.build_level("gs_ui")
	s.tags = TAGS.merged(BOLT_TAGS, true) if level >= BOLT_TAGS_LEVEL else TAGS
	if level >= NEW_TAGS_LEVEL:
		s.tags = s.tags.merged(NEW_TAGS, true)
	else:
		s.tags = s.tags.duplicate()
	for id: StringName in FcModern.ids():
		# A gun with its own silhouette (tools/build_weapon_icons.sh) takes no sprite, so the HUD draws that file.
		if s.tags.has(FcModern.borrowed_gun(id)) and not ResourceLoader.exists("res://assets/weapon_icons/%s.png" % id):
			s.tags[id] = s.tags[FcModern.borrowed_gun(id)]
	return s
