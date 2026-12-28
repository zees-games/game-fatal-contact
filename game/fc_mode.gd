extends Resource

const FcGunGameRules := preload("fc_gun_game_rules.gd")
const FcCpRules := preload("fc_cp_rules.gd")
const FcContent := preload("fc_content.gd")
const FcModern := preload("fc_modern.gd")

## The factories below return Resource and build with a bare new() on purpose: naming this script
## inside itself is a self-preload, and GDScript never frees the parser tree of a script in a
## cycle (CI perf-smoke mem_mb). Callers that want the type: `var m: FcMode = FcMode.siege()`.

## What is being played: the rules, the sides, and what damage does.
##
## [b]A mode is DATA, not a subclass.[/b] Free-for-all and team deathmatch differ only
## in what is written here, so adding one is writing a resource rather than writing a
## file — which is what makes "configurable" true rather than aspirational. A server
## names one with `mp_mode`, gs-vote can offer several, and neither has to know what
## any of them mean.
##
## The line where that stops holding is real and worth naming: a mode that changes what
## HAPPENS on an event, rather than what an event is worth, needs code. Gun game — where
## a kill replaces your weapon — is the first one that does, and it subclasses
## [GSMatchRules] and hangs it here. Everything up to that point is this resource.
##
## [codeblock]
## var mode := FcModes.by_id(&"tdm")
## game.mode = mode
## game.setup(FcMap.by_id(mode.preferred_map))
## [/codeblock]

## What a server types, and what gs-vote would offer.
@export var id: StringName = &"ffa"

@export var display_name: String = "Free-For-All"

## One line, for a vote menu or a server listing.
@export_multiline var description: String = ""

@export_group("Rules")

## The match rules. Never null after [method validate].
##
## [b]This resource is duplicated before use.[/b] `FcGame` copies it rather than
## handing gs-match the catalogue's own object, because a `Resource` is a reference in
## GDScript and a server that adjusted a score limit at runtime would otherwise be
## editing the mode every later match reads. This family has shipped that exact aliasing
## four times — see `GSLeaderboardDef.scoped()` in the tree's notes.
@export var rules: GSMatchRules = null

@export_group("Sides")

## How many teams play. Zero or one is a free-for-all.
##
## The sides themselves come from [method teams], so a mode with three of them is a
## change here and nowhere else.
@export_range(0, 8, 1) var team_count: int = 0

@export_group("Damage")

## Whether a shot can hurt a team-mate. Meaningless with no teams.
@export var friendly_fire: bool = false

## Whether your own rocket hurts you.
##
## [b]On, deliberately, and not only for realism.[/b] Rocket jumping is a movement
## option, and taking self damage away removes the only reason to hold the rocket
## launcher over the rifle.
@export var self_damage: bool = true

@export_group("World")

## Whether monsters spawn and hunt the players.
##
## [b]A mode field rather than a server cvar, and that is the whole argument for
## [FcMode] being a resource.[/b] "Are there monsters" is not a setting an operator
## turns on top of a deathmatch — it changes what the match is, what a kill is worth
## and where you want to stand. A mode that has them and a mode that does not are two
## games, and two games are two resources.
@export var horde: bool = false

## Whether players may spawn physics props.
##
## Off in every shipped mode. A player who can wall themselves in is a player nobody
## can fight, and the props the map places are level furniture rather than a sandbox —
## see [FcProps].
@export var player_props: bool = false

## How many props the map scatters as cover, owned by nobody.
@export_range(0, 64, 1) var scatter_props: int = 0

@export_group("Weapons")

## What a player may carry in this mode: weapon ids, or `tag:<tag>` for every weapon with
## that tag (`tag:scoped` is every scoped gun). Empty is the usual loadouts.
##
## [b]Data, so an owner's "pistols only" is a copy of a file, not a request for code.[/b]
## A revolvers-only mode would be `["revolver"]`; snipers only is the loadout rule
## `mp_loadout_allow primary=tag:scoped`, not a mode.
@export var weapon_pool: PackedStringArray = PackedStringArray()

## One weapon from the pool at random on every spawn, rather than all of them.
@export var pool_random: bool = false

## Keep the knife (slot 1) whatever the pool says, so a player whose last magazine runs
## dry still has something to swing.
@export var pool_keeps_melee: bool = true

## Gun game: the weapons in order. Non-empty, a player holds the one at their score and is re-armed on every kill, and the score limit is the list's
## length — so finishing the list is winning, and "advance on a kill" is the scoreboard rather than a second counter that could disagree with it.
@export var gun_game: PackedStringArray = PackedStringArray()

## Gun game: a kill with a melee weapon (any weapon tagged `melee`) also sets the VICTIM back one gun. On by default, because it is what makes the
## knife worth carrying through a list that otherwise never uses it until the last step; off makes the knife just another kill. A victim on the first
## gun has nowhere to go back to and stays there.
@export var gun_game_melee_demotes: bool = true

@export_group("Objectives")

## Which objective layout this mode plays, or empty for none.
##
## [b]An id rather than a list of definitions, and that is deliberate.[/b] The layout is
## derived from the MAP's own extent — see [method FcObjectives.build] — so a mode
## carrying the definitions would carry `dm_atrium`'s flag positions into every map it
## was ever played on. `ffa`, `tdm` and `siege` leave it empty and are scored on kills,
## which is what [GSMatch] alone has always been enough for.
@export var objective_layout: StringName = &""

## How this mode picks a respawn site: "avoid", "weighted", "furthest" or "random"
## (`FcPlayerStack.spawn_settings`). Empty takes the server's `fc_spawn_mode`.
@export var spawn_mode: String = ""

## Scatter tunables this mode sets over the server's `fc_spawn_scatter_*` cvars, by the `FcPlayerStack.spawn_settings` key (`scatter_enemy_radius`, `scatter_seen_factor`, `scatter_min_gap`, `scatter_rest_sec`, `scatter_draws`, `scatter_protection_relief`). Empty takes the server's.
@export var spawn_scatter: Dictionary = {}

@export_group("Map")

## The map this mode is played on if nothing else says. Empty means "whatever is loaded".
##
## A team mode wants a map with tagged spawns, or both sides start in each other's
## laps — see [member FcMap.spawn_tags].
@export var preferred_map: StringName = &""


## Gun game: every kill gives you the next gun; the first through the list wins.
##
## Two sides by default (`gungame_teams`, [method set_gun_game_teams]): each player still climbs their own list, and the
## first through it wins the match for their side. The match rules are `fc_gun_game_rules.gd`, whose outcome is one
## player's level whether or not there are sides.
static func gun_game_mode(teams: bool = true) -> Resource:
	var mode := free_for_all(0)
	mode.id = &"gungame"
	mode.display_name = "Gun Game"
	mode.gun_game = PackedStringArray(FcContent.Roles.ladder(gun_game_lineup()))
	mode.rules = FcGunGameRules.from_rules(mode.rules)
	mode.rules.score_limit = mode.gun_game.size()
	mode.rules.display_name = "Gun Game"
	mode.rules.friendly_points = 0
	mode.set_gun_game_teams(teams)
	return mode


## The default gun game list's core guns, heaviest first, ending on the knife; [method gun_game_lineup] puts each modern
## gun straight after the core gun of its class. `flash` and `smoke` are left out on purpose
## ([constant GUN_GAME_LEFT_OUT]): they do no damage, so their level could only be passed with the knife.
## `headless_match` checks the list against the catalogue, so a new weapon fails it until it is placed.
const GUN_GAME_LINEUP: Array[String] = [
	"minigun", "beamer", "lmg", "quad_launcher", "launcher", "grenade_launcher",
	"rifle", "bullpup", "battle_rifle", "burst_rifle", "smg", "carbine",
	"shotgun", "drum_shotgun", "charge_rifle", "marksman", "sniper",
	"machine_pistol", "revolver", "pistol", "derringer",
	"incendiary", "sticky", "frag", "knife",
]

## [constant GUN_GAME_LINEUP] with the pack's modern roster in it, one level per gun.
# hot-script: menu the ladder of the mode list, built when the modes are listed
static func gun_game_lineup() -> Array[String]:
	var table := FcContent.weapon_table()
	var modern := FcModern.ids()
	var out: Array[String] = []
	var core := {}

	for id in GUN_GAME_LINEUP:
		core[StringName(id)] = id

	# Each modern gun under the core gun whose model it borrows.
	core = FcModern.register_modern(core)

	for id in GUN_GAME_LINEUP:
		out.append(id)
		for gun in modern:
			if core.get(gun) == id and table.has(gun):
				out.append(String(gun))

	return out


## Catalogue weapons the default gun game list leaves out, and why.
const GUN_GAME_LEFT_OUT := {"flash": "does no damage", "smoke": "does no damage"}


## Gun game with two sides (true) or everybody for themselves (false). Changes the sides and the rules together,
## because `validate` refuses a mode whose two halves disagree. Nothing for a mode that is not a gun game.
func set_gun_game_teams(teams: bool) -> void:
	if gun_game.is_empty() or rules == null:
		return
	team_count = 2 if teams else 0
	rules.team_based = teams
	description = (
		"Two sides; every kill gives you a different gun. The first player through the list wins it for their side."
		if teams else "Every kill gives you a different gun. First through the list wins."
	)


## Whether this mode decides what a player carries, rather than their loadout.
func arms_players() -> bool:
	return not gun_game.is_empty() or not weapon_pool.is_empty()


## The weapon ids [member weapon_pool] names, against [param catalogue]: ids it has, and
## every id carrying a `tag:` named. In catalogue order, so a random pick is the same on
## every machine given the same seed.
func pool_ids(catalogue: GSWeaponCatalogue) -> Array[StringName]:
	var out: Array[StringName] = []
	for entry in weapon_pool:
		if entry.begins_with("tag:"):
			for id in catalogue.ids_with_tag(StringName(entry.substr(4))):
				if not out.has(id):
					out.append(id)
			continue
		# A named gun the weapon set took out of play is its stand-in, as in the gun game list.
		var now := FcContent.Roles.stand_in(StringName(entry))
		if catalogue.has(now) and not out.has(now):
			out.append(now)
	return out


## Free-for-all: everybody against everybody, first to the score limit.
static func free_for_all(limit: int = 25) -> Resource:
	var mode := new()
	mode.id = &"ffa"
	mode.display_name = "Free-For-All"
	mode.description = "Everybody for themselves. First to %d." % limit
	mode.team_count = 0
	mode.friendly_fire = false
	mode.self_damage = true
	mode.preferred_map = &"dm_atrium"

	var rules := GSMatchRules.deathmatch(limit)
	rules.display_name = "Free-For-All"
	rules.respawn_delay_sec = 2.0
	rules.spawn_protection_sec = 1.5
	rules.warmup_sec = 0.0
	rules.countdown_sec = 5.0
	rules.min_players = 2
	rules.intermission_sec = 8.0
	rules.match_end_sec = 15.0
	rules.suicide_points = -1
	mode.rules = rules

	return mode


## Siege: a free-for-all with monsters in it, and cover you can move.
##
## [b]The mode that exists to run the joins.[/b] It is the only shipped configuration
## where gs-npc, gs-npc-ai, gs-npc-ai-director and gs-props are all live at once
## alongside the five this game already ran — and by this family's own repeated lesson,
## that is where the bugs are rather than in any one of them.
##
## It is also a real game rather than a test fixture. Monsters make the middle of the
## map expensive to hold, and movable cover is the only answer to that a player can
## build themselves — which is the trade the raised centre of `dm_box` has always
## wanted and never had.
static func siege(limit: int = 20) -> Resource:
	var mode := new()
	mode.id = &"siege"
	mode.display_name = "Siege"
	mode.description = "Everybody for themselves, with monsters in the middle and cover you can move."
	mode.team_count = 0
	mode.friendly_fire = false
	mode.self_damage = true
	mode.horde = true
	mode.player_props = true
	mode.scatter_props = 8
	mode.preferred_map = &"dm_box"

	var rules := GSMatchRules.deathmatch(limit)
	rules.display_name = "Siege"
	# Shorter than free-for-all's. Dying to a monster is not the same as losing a
	# duel, and a long wait after one is a punishment for the wrong thing.
	rules.respawn_delay_sec = 1.5
	rules.spawn_protection_sec = 2.5
	rules.warmup_sec = 0.0
	rules.countdown_sec = 5.0
	rules.min_players = 1
	rules.intermission_sec = 8.0
	rules.match_end_sec = 15.0
	rules.suicide_points = -1
	mode.rules = rules

	return mode


## Team deathmatch: two sides, a shared score, and no shooting your own.
static func team_deathmatch(limit: int = 75) -> Resource:
	var mode := new()
	mode.id = &"tdm"
	mode.display_name = "Team Deathmatch"
	mode.description = "Red against Blue. First side to %d." % limit
	mode.team_count = 2
	# Off, and the scoring says why: a team kill is worth -1 and does not count towards
	# the killer's total, so friendly fire would only ever cost the shooter. Turning it
	# on is a server's choice, not a mode's default.
	mode.friendly_fire = false
	mode.self_damage = true
	mode.preferred_map = &"dm_atrium"

	var rules := GSMatchRules.team_deathmatch(limit)
	rules.display_name = "Team Deathmatch"
	rules.respawn_delay_sec = 3.0
	rules.spawn_protection_sec = 2.0
	rules.warmup_sec = 0.0
	rules.countdown_sec = 5.0
	rules.min_players = 2
	rules.intermission_sec = 8.0
	rules.match_end_sec = 15.0
	rules.suicide_points = -1
	rules.friendly_points = -1
	mode.rules = rules

	return mode


## King of the hill: one point, two clocks, and the clock that runs is the owner's.
##
## [b]The mode that made this game need gs-objective.[/b] Everything before it is
## scored on kills, so [GSMatch] alone was enough; this one is scored on **holding a
## place**, and the difference is not a score limit — it is a capture curve where the
## second player is worth half a player, a block that pauses rather than undoes, a
## partial capture that decays over a minute, and a clock that FREEZES rather than
## resetting when the point changes hands. That last one is the whole tension of the
## mode and it is the thing every hand-written version gets wrong.
static func king_of_the_hill() -> Resource:
	var mode := new()
	mode.id = &"koth"
	mode.display_name = "King of the Hill"
	mode.description = "One point in the middle. Hold it for ninety seconds."
	mode.team_count = 2
	mode.friendly_fire = false
	mode.self_damage = true
	mode.objective_layout = &"koth"
	mode.preferred_map = &"dm_atrium"

	# One point wins it. The objective IS the score, so a kill limit on top would be a
	# second way to end a round that nobody is playing for.
	var rules := GSMatchRules.team_deathmatch(1)
	rules.display_name = "King of the Hill"
	rules.respawn_delay_sec = 5.0
	rules.spawn_protection_sec = 2.0
	rules.warmup_sec = 0.0
	rules.countdown_sec = 5.0
	rules.min_players = 2
	rules.intermission_sec = 8.0
	rules.match_end_sec = 15.0
	rules.suicide_points = 0
	rules.friendly_points = -1
	mode.rules = rules

	return mode


## The one place the control point mode's name is spelled.
const CONTROL_POINT_NAME := "Control Point"


## Control point: a line of points, each side starts owning its own end, and a side may
## take only the point next to one it holds. Holding every point wins the round, so the
## score is sweeps and kills are worth nothing (docs/modes.md, docs/control-points.md).
static func control_point(limit: int = 1) -> Resource:
	var mode := new()
	mode.id = &"cp"
	mode.display_name = CONTROL_POINT_NAME
	mode.description = "Take the points in order. Hold them all to win."
	mode.team_count = 2
	mode.friendly_fire = false
	mode.self_damage = true
	mode.objective_layout = &"cp"
	mode.preferred_map = &"dm_atrium"

	var rules := GSMatchRules.team_deathmatch(limit)
	rules.display_name = CONTROL_POINT_NAME
	rules.respawn_delay_sec = 5.0
	rules.spawn_protection_sec = 2.0
	rules.warmup_sec = 0.0
	rules.countdown_sec = 5.0
	rules.min_players = 2
	rules.intermission_sec = 8.0
	rules.match_end_sec = 15.0
	rules.suicide_points = 0
	rules.kill_points = 0
	rules.friendly_points = 0
	rules.assist_points = 0
	rules.time_limit_sec = 0.0
	mode.rules = FcGunGameRules.from_rules(rules, FcCpRules.new())

	return mode


## Capture the flag: theirs to yours, and yours has to be home.
##
## The respawn is long on purpose. A capture is a journey across the map and a defender
## who is back in three seconds makes it one nobody completes; five seconds is what
## turns a kill near the flag into time on the clock.
static func capture_the_flag(limit: int = 3) -> Resource:
	var mode := new()
	mode.id = &"ctf"
	mode.display_name = "Capture the Flag"
	mode.description = "Take theirs to yours. First side to %d." % limit
	mode.team_count = 2
	mode.friendly_fire = false
	mode.self_damage = true
	mode.objective_layout = &"ctf"
	mode.preferred_map = &"dm_atrium"

	var rules := GSMatchRules.team_deathmatch(limit)
	rules.display_name = "Capture the Flag"
	rules.respawn_delay_sec = 5.0
	rules.spawn_protection_sec = 2.0
	rules.warmup_sec = 0.0
	rules.countdown_sec = 5.0
	rules.min_players = 2
	rules.intermission_sec = 8.0
	rules.match_end_sec = 15.0
	# Zero, not -1: a carrier who jumps into a pit to deny a capture has already given
	# the flag back, and charging them a point for it as well is paying twice for one
	# mistake. Deathmatch charges -1 because there the death IS the mistake.
	rules.suicide_points = 0
	# The score is captures and nothing else (owner: a side was on 8 with fewer
	# captures, and kills reaching the capture limit ended the match). Kills still count as
	# kills on the scoreboard; they are just worth no points.
	rules.kill_points = 0
	rules.friendly_points = 0
	rules.assist_points = 0
	# No clock unless `fc_ctf_timelimit` asks for one: the 600 s deathmatch default
	# ended flag games mid-push.
	rules.time_limit_sec = 0.0
	mode.rules = rules

	return mode


## The sides this mode plays with, ready to hand to a [GSTeamManager].
##
## [b]The spawn tags are the point.[/b] `GSTeam.spawn_tag` is what sends a side to its
## own end of the map, and it is read by `GSMatch._spawn_for`; a team mode whose teams
## have no tag spawns both sides out of one pool, which on a symmetric map means each
## side spawning in the other's base about half the time. The tags here are the ones
## `FcMap` writes — see [member FcMap.spawn_tags].
func teams() -> Array[GSTeam]:
	var out: Array[GSTeam] = []

	if team_count <= 1:
		return out

	var pair := GSTeam.standard_pair()
	pair[0].spawn_tag = &"red"
	pair[1].spawn_tag = &"blue"
	out.append_array(pair)

	# Sides past the pair have no end of the map of their own (spawn_tag empty: the shared pool);
	# fc_team_menu.gd names and colours them.
	for index in range(2, mini(team_count, 8)):
		out.append(GSTeam.make(index + 1, "Team %d" % (index + 1)))

	out.resize(mini(team_count, 8))

	return out


func is_team_mode() -> bool:
	return team_count >= 2


func validate() -> GSResult:
	if id == &"":
		return GSResult.fail(GSError.CODE_INVALID, "A mode needs an id.")

	if rules == null:
		return GSResult.fail(
			GSError.CODE_INVALID, "Mode '%s' has no rules." % id
		)

	# A mode's two halves have to agree, and nothing else checks it. `team_based` is
	# what gs-match reads to decide whether to assign anybody a side at all, so a mode
	# claiming two teams over free-for-all rules puts everyone on no team and scores
	# them individually while calling itself Team Deathmatch — correct at every point
	# inside gs-match, and wrong.
	if is_team_mode() != rules.team_based:
		return GSResult.fail(
			GSError.CODE_INVALID,
			(
				"Mode '%s' has team_count %d but rules.team_based is %s."
				% [id, team_count, str(rules.team_based)]
			)
		)

	if not gun_game.is_empty() and rules.score_limit != gun_game.size():
		return GSResult.fail(
			GSError.CODE_INVALID,
			"Mode '%s' is gun game over %d weapons but its score limit is %d." % [
				id, gun_game.size(), rules.score_limit
			]
		)

	return rules.validate().wrap("Mode '%s' has unusable rules." % id)


func describe() -> Dictionary:
	return {
		"id": id,
		"display_name": display_name,
		"team_count": team_count,
		"friendly_fire": friendly_fire,
		"self_damage": self_damage,
		"preferred_map": preferred_map,
		"horde": horde,
		"player_props": player_props,
		"scatter_props": scatter_props,
		"score_limit": rules.score_limit if rules != null else 0,
		"team_based": rules.team_based if rules != null else false,
	}


func _to_string() -> String:
	return "FcMode(%s, %d team(s))" % [id, team_count]

