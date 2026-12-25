extends RefCounted

## Every key this game reads, as one gs-menu [GSMenuBindings] table: the action, the
## setting that stores it, the words on the Controls page, the default and the card it
## goes on.
##
## [b]A table, because four things read it and they must never disagree:[/b] the InputMap,
## the settings document (one binding setting per row, declared by
## [method GSMenuBindings.add_to_schema]), the menu's Controls page and its help screen.
## Before gs-menu this game had gs-ui's rebinder, which filtered the InputMap on two
## prefixes and saved to a file of its own beside the settings document.
##
## [b]Every key the client reads is a row, and is read through its action[/b]
## (`Input.is_action_pressed`, `event.is_action`), never a keycode. Until 2026-10-11 fire,
## aim, reload, the slots, the launch, the bash, the prop keys and push to talk were
## keycodes in `FcClient`, and the Controls page could only list them as fixed.
##
## [b]The props-mode keys are the launch's and the bash's.[/b] In a mode where players use
## props (`FcClient.props_on_e`) the Launch key grabs and drops a prop, the Bash key
## freezes it, and the launch moves to its own row ([constant LAUNCH_PROPS], P). Not two
## more rows on E and X: two rows on one default are a conflict the table's swap cannot
## finish (binding a third action to E would move only one of them off it).
##
## [b]No noclip key.[/b] gs-player-controller registers `gs_fps_noclip` on V, which is
## push to talk here. Fatal Contact's noclip is an administrator's modifier (`noclip` at the
## console or in chat) and the motor ignores the bit unless the server granted it, so the
## client takes the role off its sampler (`FcClient.make_sampler`) and V
## is push to talk alone.

## The two chat keys keep the settings they were stored under before this table existed,
## per ACCOUNT: changing a stored setting's key or scope resets somebody's binding.
const CHAT := &"arena_chat"
const CHAT_TEAM := &"arena_chat_team"
const SCOREBOARD := &"arena_scoreboard"

const DUCK := &"gs_fps_crouch"
const WALK := &"gs_fps_walk"
## The sprint bit, which this game spends on the dash (it has no sprint).
const DASH := &"gs_fps_sprint"
const LAUNCH := &"arena_launch"
const LAUNCH_PROPS := &"arena_launch_props"
const FIRE := &"arena_fire"
const AIM := &"arena_aim"
const BASH := &"arena_bash"
const FLASHLIGHT := &"arena_flashlight"
const RELOAD := &"arena_reload"
## Look the gun in hand over (fc-weapons' inspect clip). Fire, aim, reload or a switch cut it short.
const INSPECT := &"arena_inspect"
## Slots 1 to 5: melee, sidearm, primary, heavy, throwable (the pack's five).
const SLOTS: Array[StringName] = [
	&"arena_slot_1", &"arena_slot_2", &"arena_slot_3", &"arena_slot_4", &"arena_slot_5",
]
const SLOT_NAMES: Array[String] = ["melee", "sidearm", "primary", "heavy", "throwable"]
## The wheel. Godot numbers its two directions as mouse buttons 4 (up) and 5 (down).
const WEAPON_PREVIOUS := &"arena_weapon_previous"
const WEAPON_NEXT := &"arena_weapon_next"
const WEAPON_LAST := &"arena_weapon_last"
## Steps a scope to its next zoom level (fc-weapons AwViewModel.cycle_zoom, API 37). The wheel does the same while scoped.
const SCOPE_ZOOM := &"arena_scope_zoom"
const PUNT := &"arena_punt"
## Takes out the grenade, throws it and puts the weapon from before back (fc_quick_nade.gd).
const QUICK_NADE := &"arena_quick_grenade"
const FIRE_MODE := &"arena_fire_mode"
## The attachments menu on the gun in hand (gs-weapon's action, so its menu closes on the same key).
const ATTACH := GSWeaponAttachMenu.ACTION
const WEAPON_DROP := &"arena_weapon_drop"
const USE := &"arena_use"
const VEHICLE := &"fc_vehicle_use"
const VEHICLE_SEAT := &"fc_vehicle_seat"
const VEHICLE_HORN := &"fc_vehicle_horn"
## First or third person, where the server allows it (`mp_forceview`).
const VIEW := &"arena_view"
## The spectator's free camera, on and off (`mp_freeroam`). Its flying keys are the movement keys.
const ROAM := &"arena_roam"
## gs-voice's action (GSVoiceManager.TALK_ACTION), so the talk key is one setting with every
## other game's; still stored as bind_voice.
const VOICE := &"gs_voice_talk"
const VOICE_GAG := &"voice_gag"
const VOICE_MUTE := &"voice_mute"


## Whether C is Duck's second key: Duck on its default and no other row on C. The vehicle seat row does not count:
## it acts only in a seat, and counting it took slide and crouch off C for everyone.
static func slide_takes_c(table: GSMenuBindings, settings: GSSettingsManager) -> bool:
	var duck := table.row_for_action(DUCK)
	if duck.is_empty() or table.stored(duck, settings) != str(duck["default"]):
		return false
	var c := GSInputBinding.from_text("C")
	for row in table.rows:
		if row["action"] == DUCK or row["action"] == VEHICLE_SEAT:
			continue
		var other := GSInputBinding.from_text(table.stored(row, settings))
		if other != null and GSMenuBindings.same_input(c, other):
			return false
	return true


## The key table. The wheel rows are written by name ("Wheel up" / "Wheel down"): a pack
## asks for gs-ui 4 (requires.floor.json), and gs-ui names the wheel from level 2.
static func make() -> GSMenuBindings:
	var keys := GSMenuBindings.new()
	# Duck is also the slide: a slide IS a duck at a run. C is added beside it while the row
	# is on its default and no other row has C ([method FcClient._add_slide_key]).
	keys.add_movement("Movement", "Ctrl", "Duck / slide")
	keys.add(WALK, &"bind_walk", "Walk", "Alt", "Movement")
	keys.add(DASH, &"bind_dash", "Dash / hold breath", "Shift", "Movement")
	keys.add(LAUNCH, &"bind_launch", "Launch (grab a prop in a props mode)", "E", "Movement")
	keys.add(LAUNCH_PROPS, &"bind_launch_props", "Launch, in a props mode", "P", "Movement")

	keys.add(FIRE, &"bind_fire", "Fire", "Mouse 1", "Weapons")
	keys.add(AIM, &"bind_aim", "Aim (quick melee with Right mouse when aim is off)", "Mouse 2", "Weapons")
	keys.add(BASH, &"bind_bash", "Quick melee (freezes a prop in a props mode)", "X", "Weapons")
	keys.add(FLASHLIGHT, &"bind_flashlight", "Flashlight", "F", "Weapons")
	keys.add(RELOAD, &"bind_reload", "Reload", "R", "Weapons")
	keys.add(INSPECT, &"bind_inspect", "Inspect the weapon in hand", "L", "Weapons")
	for i in range(SLOTS.size()):
		keys.add(SLOTS[i], StringName("bind_slot_%d" % (i + 1)),
			"Slot %d: %s" % [i + 1, SLOT_NAMES[i]], str(i + 1), "Weapons")
	keys.add(WEAPON_PREVIOUS, &"bind_weapon_previous", "Previous weapon", "Wheel up", "Weapons")
	keys.add(WEAPON_NEXT, &"bind_weapon_next", "Next weapon", "Wheel down", "Weapons")
	keys.add(WEAPON_LAST, &"bind_weapon_last", "Last weapon", "Q", "Weapons")
	keys.add(SCOPE_ZOOM, &"bind_scope_zoom", "Scope zoom level (the wheel does it too while scoped)", "O", "Weapons")
	keys.add(QUICK_NADE, &"bind_quick_grenade", "Throw a grenade (hold to cook it)", "Mouse 3", "Weapons")
	keys.add(WEAPON_DROP, &"bind_weapon_drop", "Drop the weapon in hand (picks up the one at your feet)", "G", "Weapons")
	keys.add(USE, &"bind_use", "Pick up the dropped weapon you are looking at", "E", "Weapons")
	keys.add(VEHICLE, &"bind_fc_vehicle", "Get in or out of a vehicle", "E", "Vehicles")
	keys.add(VEHICLE_SEAT, &"bind_fc_vehicle_seat", "Next seat in a vehicle", "C", "Vehicles")
	keys.add(VEHICLE_HORN, &"bind_fc_vehicle_horn", "Vehicle horn (driver)", "CapsLock", "Vehicles")
	keys.add(PUNT, &"bind_punt", "Punt a prop", "Z", "Weapons")
	keys.add(FIRE_MODE, &"bind_fire_mode", "Cycle fire mode (semi / burst / auto)", "N", "Weapons")
	keys.add(ATTACH, &"bind_attach", "Attachments on the weapon in hand", "I", "Weapons")

	keys.add(CHAT, &"chat_open_key", "Chat", "Y", "Chat", GSSettingsDef.Scope.ACCOUNT)
	keys.add(CHAT_TEAM, &"chat_team_key", "Team chat", "U", "Chat", GSSettingsDef.Scope.ACCOUNT)
	keys.add(VOICE, &"bind_voice", "Push to talk", "V", "Chat")
	# Look at a player and press (gs-game's GSGameClient): G is the drop and H is help here.
	keys.add(VOICE_GAG, &"bind_voice_gag", "Look at a player: stop (or resume) hearing them", "J", "Chat")
	keys.add(VOICE_MUTE, &"bind_voice_mute", "Look at a player: mute (or unmute) their voice and chat", "K", "Chat")
	keys.add(SCOREBOARD, &"bind_scoreboard", "Scoreboard (hold)", "Tab", "Interface")
	keys.add(VIEW, &"bind_view", "First or third person, where the server allows it", "F5", "Interface")
	keys.add(ROAM, &"bind_roam", "Free camera while spectating (move keys fly, Dash fast, Walk slow)", "T", "Interface")
	# H opens help, in every game of the family (gs-menu's `gs_menu_help`).
	keys.add_help("Interface")
	# M is the map menu, in every game of the family (gs-menu's `gs_menu_maps`).
	var _m := keys.add_maps("Interface")
	# B is the loadout menu (gs-menu's `gs_menu_loadout`), where the host has it (API 6).
	if GSAddonApi.build_level("gs_menu") >= 21 and keys.has_method(&"add_modes"):
		var _g: Variant = keys.call(&"add_modes", "Interface")
	if GSAddonApi.build_level("gs_menu") >= 6 and keys.has_method(&"add_loadout"):
		var _l: Variant = keys.call(&"add_loadout", "Weapons")
	# Period is the team menu (gs-menu API 17): the teams, or Play and Spectate in a free-for-all.
	if GSAddonApi.build_level("gs_menu") >= 17 and keys.has_method(&"add_teams"):
		var _t: Variant = keys.call(&"add_teams", "Interface")
	GSGameMapEditMode.add_binding(keys)
	var _r := keys.renamed(&"bind_bash", ["F"]).renamed(&"bind_launch_props", ["X", "N"]).renamed(&"bind_fire_mode", ["L"]) \
		.renamed(&"bind_weapon_last", ["Z"]).renamed(&"bind_weapon_drop", ["Q"]).renamed(&"bind_punt", ["G"]).renamed(&"bind_scope_zoom", ["Mouse 3"])
	return keys
