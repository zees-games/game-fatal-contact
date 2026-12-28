extends RefCounted

const FcMode := preload("fc_mode.gd")

## Every mode this game ships, by id.
##
## [b]The same shape as `FcMap.by_id` / `ids`, on purpose.[/b] A server names a mode
## with a string, a console command lists them, and gs-vote's `GSVoteListSource` can
## be handed [method ids] without either end knowing what a mode is. Nothing here
## imports gs-vote or gs-server.
##
## Every call builds a FRESH resource. Handing out a shared one would let a server that
## adjusted a score limit at runtime edit the mode every later match reads — the
## `Dictionary`-is-a-reference aliasing this family has now shipped four times.

const CHANNEL := "arena.modes"

## What a solo game and a server play when nothing names a mode, and on which built-in map.
const DEFAULT_ID := &"tdm"
const DEFAULT_MAP_ID := &"dm_atrium"

## Mode ids that were removed, and the mode a saved config, vote or cvar naming one gets.
## "snipers" (Only Snipers) is now the loadout rule `mp_loadout_allow "primary=tag:scoped"`.
const LEGACY_IDS := {&"snipers": &"ffa"}


## Every mode, freshly built.
static func all() -> Array[FcMode]:
	return [
		FcMode.free_for_all(),
		FcMode.team_deathmatch(),
		FcMode.siege(),
		FcMode.king_of_the_hill(),
		FcMode.capture_the_flag(),
		FcMode.gun_game_mode(),
		# Appended: a mode's index travels in RULES (mode_index).
		FcMode.control_point(),
	]


## The ids of [method all], in its order. A list of names, so asking for one builds no mode: Gun Game's builds the
## whole weapon catalogue for its ladder, about 65 ms a time.
const IDS: Array[StringName] = [&"ffa", &"tdm", &"siege", &"koth", &"ctf", &"gungame", &"cp"]

static var _listed: Array[FcMode] = []


## The ids a server or a vote can name.
static func ids() -> Array[StringName]:
	return IDS.duplicate()


## [method all], built once and shared: for menus and ballots, which only read a mode's name and flags.
## Never change one, and never play one; [method by_id] gives a fresh copy for that.
# hot-script: menu the mode names and flags a map menu or ballot lists
static func listed() -> Array[FcMode]:
	if _listed.is_empty():
		_listed = all()
	return _listed


## A mode by id, or null. Callers report their own error: what to do about an unknown
## mode differs between a server booting, a vote resolving and a test.
static func by_id(id: StringName) -> FcMode:
	var legacy: StringName = LEGACY_IDS.get(id, &"")
	if legacy != &"":
		GSLog.warn(CHANNEL, "deprecated mode id, using its replacement; snipers only is now the server rule `mp_loadout_allow primary=tag:scoped`", {"wanted": str(id), "using": str(legacy)})
		id = legacy
	match id:
		&"ffa": return FcMode.free_for_all()
		&"tdm": return FcMode.team_deathmatch()
		&"siege": return FcMode.siege()
		&"koth": return FcMode.king_of_the_hill()
		&"ctf": return FcMode.capture_the_flag()
		&"gungame": return FcMode.gun_game_mode()
		&"cp": return FcMode.control_point()

	return null


## A mode by id, or the default, saying so.
##
## [b]A server must not fail to boot over a typo in one cvar.[/b] It falls back to
## free-for-all and logs which name it did not recognise — the alternative is a
## dedicated server that exits at 3am because somebody wrote `mp_mode teamdm`.
static func by_id_or_default(id: StringName) -> FcMode:
	var mode := by_id(id)

	if mode != null:
		return mode

	if id != &"":
		GSLog.warn(
			CHANNEL,
			"unknown mode, using free-for-all",
			{"wanted": str(id), "known": str(ids())}
		)

	return FcMode.free_for_all()


## One line each, for a console command or a vote menu.
static func describe_lines() -> Array[String]:
	var out: Array[String] = []

	for mode in all():
		out.append(
			"%-6s %-18s %s"
			% [
				str(mode.id),
				mode.display_name,
				("%d teams" % mode.team_count) if mode.is_team_mode() else "free-for-all"
			]
		)

	return out
