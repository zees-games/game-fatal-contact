The FC server tick runs in six phases. Each phase has a gs-sim (Rust) path and a GDScript fallback. `sv_native_tick` is the master switch for all of them (`game/fc_native_phases.gd`).

| Phase | Cvars the master writes |
|---|---|
| players | `sv_native_players`, `sv_native_use_clocks`, `sv_native_slots`, `sv_native_activity`, `sv_native_player_pass`, `sv_native_post_head`, `sv_native_lanes`, `sv_wide_lanes`, `sv_native_players_rows`, `sv_native_pre_states`, `sv_native_weapon_lanes`, `sv_native_weapon_spread`, `sv_native_fire`, `sv_native_vitals`, `sv_native_weapon_clock`, `sv_native_settled`, `sv_native_turns`, `sv_native_walk`, `sv_native_walk_quiet`, `sv_native_walk_rows`, `sv_native_walk_spread`, `sv_native_walk_commands`, `sv_native_walk_context`, `sv_native_walk_leave`, `sv_native_walk_quiet_leave`, `sv_native_walk_told`, `sv_native_walk_views`, `sv_native_guard`, `sv_native_reload`, `sv_native_shots` |
| mirror | none: `sv_trace_mirror` is opt-in (default 0, set it by hand). The master only turns it off, until the motor's casts on the mirror match the physics space on every map (`game/fc_trace_mirror.gd`, headless_motor_mirror) |
| motor | `motor_native`, `sv_native_motor_state`, `motor_native_tick`, `motor_native_full`, `fc_hull_native`, `fc_posture_native`, `fc_mechanics_native`, `fc_tick_events` |
| bots | `bot_native*` (incl. `bot_native_resident`, `bot_native_setup`, `bot_native_gather`, `bot_native_proj`, `bot_native_tier_rows`), `fc_bot_pvs_native`, `fc_hull_grid_native` |
| shots | `sv_native_shots`, `sv_native_unlag`, `sv_native_projectiles` |
| snapshots | `net_pack_native`, `sv_net_pull_*native`, `sv_native_snapshots`, `sv_net_pull_batch`, `sv_net_submit_batch` (every peer's snapshot build handed to gs-sim's net core in one call, gs-net 29) |
| pool | `sv_native_pool_threads` (0 = one worker per core, 1 = caller only, no cap), `sv_native_pool_spin_usec` (0 = park at once); bound to gs-sim `GSSimPool.set_max_threads` / `set_spin_usec`, a no-op on a gs-sim older than v0.2.52 |

`sv_native_scores` (`game/fc_score_wire.gd`) is outside the master switch: the scoreboard's records write to gs-sim's `GSSimScoreTable`, which answers the round's score limit and head counts and builds the SCORE and TEAM messages, only when a counter moved.

`sv_native_zones` (`game/fc_player_zones.gd`): `GSSimPlayerZones` names the living players whose hull is near a hurt volume, a resupply locker or the jail's button. The script tests each one named and does what follows (damage, healing, ammunition, the press); at 0, or without the class, it walks the players. The kill view asks `GSSimKillViewBatch.due` whose turn it is the same way, under `sv_killview_native`.

`sv_native_progress` (`game/fc_goal_table.gd`): `GSSimGoals` holds each player's goal values, unlocks and unfiled playtime, written when the stats link or the achievement tracker writes them. The kill, shot and damage handlers ask it for the nearest goal instead of walking the catalogue. Counting and unlocking stay with GameSpice Stats and Achievements.

`sv_native_horde` (`game/fc_horde_rows.gd`): `GSSimLivingPlayers` reads the living players off their native rows for the horde: whom the monsters perceive and how loud each is, where the party stood, and, after the monsters ticked, the health the wave director paces by. gs-npc (API 16) and gs-npc-ai-director (API 5) take them as rows. With an older addon, a stale row or 0, the script walks the players. Still script: the heat map's samples, the monsters' brains and the waves (headless_horde_parity).

## Players' pre-motor pass (`sv_native_player_pass`)

The batched loop gathers each ticking player's body gate inputs and ladder move into rows (`FcPlayerBody.pre_row`), and one `GSSimServerTick.pre` call answers them. `FcPlayerBody.pre_apply` writes the answers back. The states match `tick_pre` then `body_delta` to the bit (headless_player_pass_parity). Set it to 0, or run without the library, to use the per-player script.

## Players' post-head pass (`sv_native_post_head`)

After the batched loop's motor run, one `GSSimServerTick.post_head` call answers every motor row: whether the tick may skip the map's volumes (the prefilter's clear mark, the body's reaches, and feet within the slack of the tick start), the hitbox height scale and the end feet (`game/fc_post_head_pass.gd`). A player whose row says skip, and whose state still stands on those feet, takes `FcPlayerBody._post_head_fast`; every other player takes the script path, so a disagreement only costs time. The states, hitbox scales and moved marks match the script to the bit in both lanes (headless_post_head_parity, on the converted map and on dm_box; its verify play, `FcPlayerBody.head_verify`, runs the script after every answered row and counts the rows that differ). On a built-in map (no mechanics, pits never followed) the prefilter marks every player clear, so the fast head is the usual one there too. Set it to 0, or run without the library, to use the per-player script.

## Weapon lanes (`sv_native_lanes`)

After the head, each player asks which lane its weapon takes this tick: idle (`would_idle`), cooling inside its cadence (`would_cool`), or the full tick. With the cvar on, one rig call (`AwWeaponRig.lane_for`, fc-weapons 74) answers both. gs-weapon 79 keeps the arsenal's lane inputs in a packed row, written by its setters, and gs-sim's `GSSimWeaponLanes` reads that row in one call. A row older than the arsenal's revision is refreshed first, and anything the kernel cannot judge (a custom behaviour that reads the context) goes to the script. 2 checks every answer against the script and counts `GSWeaponArsenal.lane_misses`; gs-weapon's weapon_selftest checks the same over its rest stream. Set it to 0 for the two script asks.

`sv_wide_lanes` (gs-weapon 87, fc-weapons 75, gs-sim's `GSSimPlayerState` API 8) gives the two lanes three more ticks that fire nothing: the one a trigger comes up on (only for behaviours that do not listen for the release), a trigger held through a switch that is not due, and a held burst trigger between its shots. The weapon state is the full tick's, except the refusal text of a tick that fired nothing. With an older addon or library the cvar stays 0.

## Players' outcome post in the flush (`fc_post_outcome_fast`)

The flush (`tb_flush`, `_flush_posts` in `game/fc_game_idle.gd`) posts each waiting player's weapon outcome in roster order. Most outcomes are empty: no shots, no spawns, and the player is not spawn-protected. With the cvar on, such an outcome only clears the protection record, which is what the full post does for it; the shot append, the horde's fire note and the rockets' accept are skipped. This is script, not gs-sim: every input is an object read the full path also makes, so a Rust call would marshal the same reads and save nothing. `headless_post_outcome_parity` plays the same match with the cvar off and on in both batched lanes. States, health, protection and resolved shots must match to the bit. Fine laps: `tf_rows` (posture rows), `p_weapons` (idle batch) and `tf_post` (the posting loop); `pm_mark` (the per-player volume ask) is inside `p_mechanics`, not `p_hitbox`.

## Resident player state

`GSSimServerTick.state()` is gs-sim's `GSSimPlayerState`: one row per player that stays from tick to tick, holding the team, alive, health, armour, last hurt tick, eye and aim heights and the weapon in hand. Position, velocity, yaw and mode are the motor's own resident row, joined by `GSFpsMotor.batch_key`, so they are not written twice.

- `game/fc_player_row.gd` writes a value when it changes: GSHealth's signals, `GSWeaponArsenal.held_changed` and the team setter. Code that writes the health node's fields directly calls `player.state_row.push_vitals()` after it. GSHealth is still the object the rules act on; the row is what native code reads.
- `FcNativeTick` binds the rows when the roster is rebuilt (`_roster_gen`) and then begins each tick with `begin_state()`: no row is packed and no player object is read for it.
- `sv_native_weapon_lanes` (`game/fc_lane_pass.gd`): the arsenal's lane row (`GSWeaponArsenal.lane_push`, gs-weapon 81) and the command are written when they change, and one `run_lanes` call (API 2) answers every player's lane: idle, cooling or the full tick. `tick_post_head` takes the answer while the row and the command are still the ones asked about, else the script's `would_idle` and `would_cool`. The library or addon missing leaves all of it to the script.
- `sv_native_weapon_spread` (`game/fc_spread_pass.gd`): from a weapon's second idle tick in a row its spread state (bloom, recoil recovery, cone) is lent to the table (`GSWeaponArsenal.idle_lend`, gs-weapon 82) and one `run_spreads` call (API 3) ticks every lent state from the motor's row and the last hurt tick. Any script read or write of the state, a weapon number changing or the row going away takes it back first. Spawn protection, a first-person rig, a map mechanic that moved the player after the motor keep the idle batch. A trigger held inside the cadence lends the same way (`cooling_lend`, gs-weapon 83): the arsenal still counts the held tick and buffer in script (`cooling_lent_tick`), with no posture row or batch entry, and a finishing reload takes the full cooling tick.
- `sv_native_weapon_clock` (`GSWeaponArsenal.clock_loans`, gs-weapon 86, `GSSimPlayerState` API 5): the table also counts the held trigger of a lent cooling weapon. `cooling_clock` answers the first tick with a reload, buffer expiry or dry click due, and until then, or until the weapon's row or the command changes, `FcPlayerRow.cooling_tick` makes no arsenal call. Reading `_held_ticks` takes the loan back. A loan keeps the side it started with when the cvar turns (headless_weapon_clock_parity).
- `sv_native_fire` (`GSWeaponHitscan.native_fire`, gs-weapon 85): a hitscan use makes one `GSSimWeaponSpread.fire` call for its cone, recoil, pellets, bloom and the cone after it. The shot starts from the context's direction, not the command's pitch: a sprint barrel or a wall turns it in the rig first. An older library or addon keeps the four calls. gs-weapon's `_check_native_use` compares both with the script.
- `sv_native_vitals` (`game/fc_native_vitals.gd`): the row also holds the regeneration rules (`GSHealth.regen_changed`, gs-combat 9), and gs-sim owns the step (`step_regen`, API 4). `regen_at` answers the first tick a step is due after each write, so a player who is full, dead or freshly hurt makes no call at its turn; `GSHealth.regen_to` takes the stepped health and signals it. An older library or addon keeps `GSHealth.tick` (headless_vitals_parity).
- `sv_native_settled` (`game/fc_settled_pass.gd`): after the lane pass, one `run_settled` call (API 6) finds the players whose weapon rests or cools with its spread state lent, whose motor ran within the prefilter's slack of the tick start and whose feet are above the fall-out height. Their turn (`FcPlayerBody.quiet_turn`) makes the writes of `tick_post_head` without its asks and queues the spread tick; the post-head pass leaves them out. After a turn that may reach other players (a full weapon tick, a moved body, surf, demo stats) the lane and the script's side are asked again. Anything that no longer holds walks the whole turn. An older library keeps every turn in script.
- `sv_native_turns` (`game/fc_settled_pass.gd`): the settled pass asks `run_turns` (API 7) instead, for every living player whose body has nothing to do, whatever the weapon does. A player it calls quiet but not settled makes the same writes, then takes its weapon lane as before (`FcSettledPass.quiet`), so firing, reloading and switching players skip the head row and the tail's asks; the post-head pass leaves them out too. An older library keeps `run_settled` (headless_settled_parity).
- `sv_native_walk` (`game/fc_walk_spans.gd`): two or more settled players next to each other in the roster are one span. gs-player-controller's batch (level 71) offers the span and one `GSSimServerTick.walk_span` call (API 10) takes its players in order while each is alive, its spread state lent and its motor's answer the feet it was asked with, and files their hulls. The script still checks each player's command and weapon row before the call and writes the turn on the player's objects after it (`FcSettledPass.leave`). A player who is not settled ends the span and is walked alone. Needs `fc_walk_lean`; an older library or addon walks row by row and warns once.
- `sv_native_walk_quiet` (`game/fc_walk_spans.gd`): the runs of `sv_native_walk` also go through players `run_turns` found quiet in all but the weapon, when the weapon's lane is idle or cooling (`GSSimServerTick.walk_turns`, API 11). Their body's writes follow in roster order and the weapon tick waits in the post lane as before. A player whose weapon needs its whole tick ends the run, so a shot still meets the later players where they stood. Needs `sv_native_walk` and `sv_native_turns`; an older library ends the runs at quiet players and warns once.
- `sv_native_walk_rows` (`game/fc_walk_rows.gd`): gs-sim answers the roster's weapon lanes, settled and quiet turns in one `GSSimPlayerState.run_walk` call (API 9) from its own rows, and `GSSimServerTick.walk_rows` (API 12) asks each row again as it takes a run, so a shot or a kill earlier in the walk still counts. The rows are written on change: a weapon tells the table through gs-weapon 88, the light, late shot, flag, map, hull slot and rig setters in `game/fc_player_walk_gate.gd` shut the player's gate until the next tick works it out again. Commands are still compared once a player each tick, as their fields are plain; spawn protection only without `sv_native_guard`. Used only while `sv_native_walk` takes runs; an older library or gs-weapon asks each player in script and warns once.
- `sv_native_walk_spread` (`game/fc_spread_pass.gd`): `GSSimServerTick.walk_rows` (API 13) queues the lent spread of each settled turn it takes, and one `GSSimPlayerState.run_due_spreads` call (API 11) ticks them, so script lists none of them. A player who holds sprint is still listed, as the row does not say whether the body sprints. Needs `sv_native_walk_rows`; an older library keeps the list (headless_settled_parity).
- `sv_native_walk_commands` (`game/fc_walk_rows.gd`): the roster's buttons and wanted slots go to one `GSSimPlayerState.moved_commands` call (API 12) and script writes a command only for the players it names. A player whose gate is shut is always named, as a map rule may change his buttons after the ask. Needs `sv_native_walk_rows`; an older library compares each player in script.
- `sv_native_walk_context` (`game/fc_walk_aims.gd`): one `GSSimPlayerState.walk_aims` call (API 13) answers aim, muzzle, ground and sideways speed and posture of the quiet players whose weapon needs its whole tick, from the motor columns; script pushes only their pitch. An answer counts only while the body is unwritten, the view is the one asked for and the motor batch ran no row again. Needs `sv_native_walk_rows`; an older library works each context out in script.
- `sv_native_walk_leave` (`game/fc_walk_rows.gd`): after a run, one `GSSimPlayerState.leave_walk` call (API 14) says which settled turns moved the feet, changed the command, hold sprint or cool, and `FcPlayerBody.settled_again` writes only that on the player's objects. A turn that does not follow a settled one of the tick before is written whole. Needs `sv_native_walk_spread` and `fc_walk_eyes`; an older library writes every turn whole.
- `sv_native_walk_quiet_leave` (`game/fc_walk_rows.gd`): `GSSimPlayerState.leave_turns` (API 15) answers the quiet turns of the run too, so the body's half of each is written the same way and its weapon tick waits in the post lane as before. A quiet turn the script's own volume marks refuse is walked whole and `forget_leave` drops what was booked for it. Needs `sv_native_walk_leave`.
- `sv_native_walk_told` (`game/fc_walk_told.gd`): the bot table (`GSSimBotTable.tell_to`) and net input (`tell_commands`, one call) put the tick's weapon commands into `GSSimPlayerState` (API 16), and `moved_told` names the players whose command moved, so the walk reads no command object to ask. A player nobody told for, or who holds aim, is named and pushed from his command as before. Only the net bridge's own tick has told commands. Needs `sv_native_walk_commands`.
- `sv_native_walk_views` (`game/fc_walk_views.gd`): the walk tells `GSSimPlayerState` (API 18) every asked player's pitch once a tick (`tell_pitches`), and a settled turn whose view it kept answers `LEFT_VIEW`: script writes no yaw or pitch on the command. The weapon contexts (`walk_aims_told`), the net pull's aims (`write_aims_left`) and the kill view (`record_told`) read it there; `FcPlayer.take_view` copies it back for a script that asks. Still script: the one pitch read per player, command sanitising, and the views of dead, frozen and ordinary turns and of a late shot. Needs `sv_native_walk_leave` (headless_walk_views_parity).
- `sv_native_guard` (`FcPlayerRow.push_guard`, gs-combat 11): `GSHealth.protection_changed` writes spawn protection and invulnerability to the row when they change, also in the middle of a walk, so no tick compares them. An older gs-combat, or 0, compares both fields once a player each tick.
- `sv_native_reload` (gs-weapon 89, `gs_weapon_arsenal_reload.gd`): when a reload clock ends, `GSSimPlayerState.finish_reload` (API 10) answers the rounds taken, the magazine, the reserve and the next round's tick; the arsenal applies them and emits the signals. Runs only on the tick a reload completes, so it is no per-tick saving. Shots still spend rounds in script.
- `sv_native_use_clocks` (gs-weapon 91, `gs_weapon_arsenal_reload.gd`): when a weapon is used, `GSSimPlayerState.spend_use` (API 17) answers the magazine, the reserve, the next use's tick and whether it can be paid, and `finish_switch` the clocks after a switch. When only the rounds moved, the arsenal stamps its row's slot columns instead of reading them again. The behaviour's `can_use`, `use`, `holster` and `deploy` and the signals `used`, `ammo_changed`, `switched` and `dry_used` stay script. `0`: `GSWeaponArsenal` does it in script.
- `fc_walk_lean` (script only, not a master cvar): with `sv_native_players` a settled row finishes in `_walk_settled`, without the long finish's asks, and a full weapon tick refills one `GSWeaponContext` per player instead of making one. A fine recording, demo stats, surf rides or the weapon census keep the long finish (headless_settled_parity).
- `fc_walk_eyes` (script only, not a master cvar): a settled turn leaves the player's eye and the combat's origin as they were. Only the resolve of a shot reads them, and the full or quiet turn that shot needs writes both first. 0 writes them every turn (headless_settled_parity).
- `sv_native_pre_states` (`game/fc_player_pass.gd`): the filled players call hands `GSSimServerTick.pre_states` (API 9) each controller's own state columns and six floats the columns do not hold, and the answer also says who stands clear of the map's volumes, so `FcVolumePrefilter.mark` does not walk the roster again. An older library, or a call that gave no answer, writes the thirteen floats in script and asks the marks apart (headless_players_rows_parity).
- `GSSimPlayerState.senses()` gives every player in roster order as others see them, for the bots.
- Without `GSSimPlayerState`, `GSSimServerTick` API 8, gs-player-controller level 69 or gs-weapon level 80, `_begin_script` packs the rows each tick as before; a warning names what is missing once.
- `headless_motor_batch` compares every resident row with the script's objects after every step.

## Bots' resident contact table (`bot_native_resident`)

- Part of `sb_begin` (the bots' per-tick snapshot, `FcBotThreads.SB_BEGIN`): the world's refresh packs every player into records and gs-sim builds the bots' contact table from them (`game/fc_bot_contacts.gd`).
- With the cvar on, `GSSimBotContacts.fill_resident` keeps the table from tick to tick: a row whose record is last tick's, to the bit, keeps its columns; changed, joined and moved-up rows are worked out again, and nothing is handed back to the script when no row changed.
- A weapon row whose contact, arsenal, arsenal revision (gs-weapon API 51) and slot in hand are last tick's keeps its loadout, class and rounds without a script read.
- `headless_sb_begin_parity` plays a seeded match with joins, a leave, deaths, respawns and weapon swaps three ways (off, resident with `FcBotContacts.verify`, resident) and needs the same bot commands and states every tick, no verify mismatch, and kept rows. Set it to 0, or run without the library, for a fresh table every tick.
- A resident build hands gs-sim each player's head numbers and its state's own column array (`fill_resident_parts`), so the script packs no record per player, and gs-sim writes only the rows it worked out into the table's columns, in place.
- Alive players move every tick, so their rows are worked out again; the saving is the dead and idle rows, the kept weapon rows and the skipped hand-back.

## Bots' batched setup (`bot_native_setup`)

- `FcBotCoast.begin_all` makes or keeps each thinking bot's brain in turn (`FcBots.brain_ready`). One `GSSimBotContacts.setup_plan` call then names, per bot, the brain steps not already done: register the brain in the world's map, sync its settings, assign its objective role (`FcBotCoast._setup_brains`). One `GSSimBotContacts.setup_views` call writes every bot's own view from this tick's table, applies its recoil turn and returns the teleport flags (`FcBotCoast._setup_all`).
- The plan is exact because every input of a step is a key: the world's `plan_epoch` (bumped when a brain leaves the map, a new objective is made, or any setup runs in script), the game settings' revision, the team, and a fresh flag when a bot's brain or the settings base changed. A bot whose settings follow another base syncs every tick.
- It needs a table gs-sim filled this tick; otherwise each bot is set up in script (`FcBots.setup_kept`, `FcBots.setup_rest`), the same as `think_setup`. When `setup_plan` declines (or the library lacks it) every step runs in script and the plan starts over.
- `headless_sb_begin_parity`'s second section plays the match through `FcBotThreads.think_all` with the cvar off and on and needs the same commands, states, teleport flags, last positions, handed views, brain map, settings revisions, personas and objective roles every tick.

## Bots' contact gather (`bot_native_gather`)

- With the parts table and weapon rows on, one `GSSimBotContacts.gather` call per tick reads every player's head (controller, alive, team, pitch, health) and weapon keys and writes the contact records and the rows whose weapon changed (`FcBotContacts._build_gathered`). The script then fills only the moved weapon rows (`gather_arm_rows`).
- A negative return (or a library without `gather`) drops the bot back to the script loop in the same tick, for the rest of the match.
- `bot_native_proj`: `par_begin` works out a shot's projectile tuning again only for the players in those moved rows (`FcBotContacts.take_arm_moved`); a roster change, a row gs-sim did not keep or a tick the script loop built reads every player. Under `verify` the kept tunings are compared against every player's gun each tick.
- `headless_sb_begin_parity`'s third section plays the batched match with the cvar off, on with `verify` (records and weapon rows compared every tick) and on, and needs the same digests every tick.

## Think tiers' rows and typed loadouts (`bot_native_tier_rows`, `bot_typed_loadout`, `bot_near_when_read`)

- `bot_native_tier_rows`: the think tiers read the live people's eyes and views and the live bots' places from the table gs-sim already holds (`GSSimBotContacts.world_rows`, `FcBotContacts.read_tier_rows`). Without a table, or without `world_rows`, the script loop (`FcBotContacts.tier_rows`) reads them.
- `bot_typed_loadout` (script only): a moved weapon row's loadout is read through this game's typed fields (`game/fc_bot_arms.gd`) instead of gs-bot's by-name reader.
- `bot_near_when_read` (script only): with staggered thinking and no tiers, the near cells are built only on ticks a bot asks for them.
- `headless_bot_state` needs the same digests every tick with each switch off and on, and equal rows and loadouts by `var_to_bytes`. `tools/bench/bot_state_bench.tscn -- --switch=<bots|contacts|arms>.<var>` times one switch.

## Bots' resident state (`bot_state_native`, `bot_native_command`)

- gs-sim's `GSSimBotTable` (module `bot_table`) owns each threaded bot's beat state by player id: think period, last think tick, the views a coast walks between, the commands it repeats and the recoil its view was turned by. `game/fc_bot_state.gd` is the only caller.
- Per tick: `begin` names the coasting and thinking bots, `coast` gives the coasting bots' commands, `finish` takes each thinking bot's decision once and gives its view. The schedule columns (`bot_schedule_columns`) are not used while it is on.
- With the think tiers on, the table also holds the tier schedule (`finish_tiered`, over gs-bot's native `GSSimThinkTier`): script pushes engaged, idle and rooted from the intent, the table gives each bot's beat and body rate. An older gs-sim, or a decline, runs `FcBots.schedule_tiered`.
- The matching `Mind` fields are stale while `Mind.held` is set. Call `take_back()` before reading or writing one outside FcBotState; the next tick then hands every bot over again. A tick rate change does this.
- `bot_native_command` (needs the think tiers): each intent becomes a command in the table too (`GSSimBotTable.act`, `game/fc_bot_commands.gd`): buttons, the throw's draw, cook and release, the command's limits, the beat and the turn. The table owns the throw and hands a copy to the `Mind`. Script still respawns a stranded bot, steers a surf ride, and reads the arsenal and its recoil numbers.
- `bot_state_native 0`, `bot_coast_native 0`, `bot_native_think 0`, fewer bots than `FcBotThreads.MIN_BOTS`, or a gs-sim without the module: script, from where the table left off. `headless_botthreads` plays both and needs the same digests.

## Bots' memory (`bot_native_sense`, `bot_native_recall`, `bot_native_roam`, `bot_native_style`, `bot_native_calm`, `bot_native_fight`, `bot_native_goal`, `bot_native_body`, `bot_native_walk`, `bot_native_fetch`, `bot_native_solver`)

- gs-sim's `GSSimBotMind` keeps a bot's memory: its target, when and where it was last seen, pain, sounds and the rolls made when it is lost.
- `bot_native_sense` (gs-bot API 66): noticing pain, seeing and hearing are one `sense` call a think. `bot_native_recall` (gs-bot API 67) needs it on: searching for a lost target, listening and picking the next waypoint are `recall` and `waypoint` calls.
- `bot_native_roam` (gs-bot API 68) needs `bot_native_act` on: holding a goal's post and walking the route are one `roam` call, and a hunt's nearest enemy is a `nearest_enemy` call. Script still asks for each route and takes the rides and ladders on it.
- `bot_native_style` (gs-bot API 69) needs `bot_native_act` on: a style's hiding, peeking, vantage points and rushes are `style_lead` and `style_after_fight` calls. The mind keeps the phase until script asks for it. Script still answers walkable points, waypoints, routes and rides.
- `bot_native_calm` (gs-bot API 70) needs the style, recall and roam cvars on: a bot with nobody in sight chooses among them and acts in one `act_calm` call. Picking a waypoint, asking for a route, a ride and looking over the drops go back to script.
- `bot_native_fight` (gs-bot API 71): aiming, firing, strafing and the walk in on a long standoff are one `fight_act` call, for a flag carrier and an attacker too. The mind keeps the profile and the standoff clock. Script still answers the shot's speed and the way to the goal, and fights when an aim solver leads the shot.
- `bot_native_goal` (gs-bot API 72): planning a goal is one `goal_plan` call, and a ladder ride is `climb_begin` and `climb_step`. Script still answers which waypoints there are and what is walkable, and finds the ladder.
- `bot_native_body` (gs-bot API 73) needs all the others above and `bot_native_unstick` on: a whole think's choice, intent, tricks and unstick are one `think_act` call. The mind keeps the rolls, the first shot, the strafe and the hesitation between thinks. Script goes on where it stops: a route, a waypoint, a vantage point, cover or a wall probe.
- gs-bot's script fields hold the same values (the strafe only while script acts), so either switch can change during a match and script carries on from there.
- `bot_native_walk` (gs-bot API 74): the mind owns the route. It calls `route_detail` and `ladder` on the world itself, passes the corners and begins a ride, so a think that needs a new route no longer goes back to script.
- `bot_native_fetch` (gs-bot API 75): the mind keeps the pickup errand and the drops, handed over when they changed, and walks to a weapon and takes it inside the think. Only a choice asks script, for the loadout and the sight.
- `bot_native_solver` (gs-bot API 76): an aim with a solver stays in the mind, which calls it for the lead; `GSBotAimSolver.solve` itself is native. No bot here sets a solver yet.
- Still in script: policy (off in every preset).
- An older gs-bot or gs-sim runs the script steps. gs-bot's `examples/native_parity_mind.gd` compares both to the bit, and `headless_botthreads` compares whole matches.

## Activity column (`sv_native_activity`)

- The batched players' loop notes the roster's activity in one `GSSimServerTick.activity_note` call (gs-sim API 7) instead of one `GSMatch.note_activity` per player per tick (`game/fc_activity_lane.gd`).
- Notes reach the score records only when gs-match's idle check could tell the difference (before `match_node.tick`), when a player leaves, at a match start and when the cvar goes to 0. Every `last_active_tick` write is the current tick, so the records hold the same values on the ticks the idle check reads them.
- `headless_motor_batch` plays one recorded match both ways and compares every idle kick and every record.

## Master switch

- `sv_native_tick 1` is the default. It sets every phase cvar registered in this build to 1. `0` sets them all to 0, so every phase runs its GDScript fallback.
- The phase cvars still work as overrides. A later `--cvar motor_native=0`, or a write from the console, wins until the master is written again.
- A phase cvar set to 1 without its library still runs the fallback. It never errors.

## Startup report

Each phase is placed in one of three states by checking what the build actually has. Nothing is assumed.

| Status | Meaning |
|---|---|
| absent | None of the phase's cvars are registered in this build. |
| fallback | A gs-sim class or method is missing, a cvar is 0, or the addon's own runtime switch is off. The reason is printed, and a warning is logged once. |
| native | Everything is present and on. |

- The server prints `FC_NATIVE_TICK master=1 native=[...] fallback=[...] absent=[...]` at load.
- At the end of a run, it prints `FC_NATIVE_TICK_CALLS players=N/M ...`: native and script dispatches per phase, counted by `FcNativePhases.tally`.
- A bench (`--sim_bench_sec`) also prints `SIM_HOST_NATIVE <status> | end`.

## Coverage suite

`examples/headless_native_tick_coverage` runs a dedicated server through a 31-bot CTF match on cp-orange-x3 with the master on. It fails if:

- any expected phase is on the GDScript path. Expected means the phases main has always run native, plus every phase the server reports as registered. A phase branch that lands is held to native without editing a list.
- `FC_NATIVE_TICK_CALLS` shows any script call, or shows no native call for an expected phase.

A second, short run with `sv_native_tick 0` must put every phase on the fallback and make no native calls.
