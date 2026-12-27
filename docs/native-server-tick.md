The FC server tick runs in six phases. Each phase has a gs-sim (Rust) path and a GDScript fallback. `sv_native_tick` is the master switch for all of them (`game/fc_native_phases.gd`). It writes 1 to each phase cvar.

| Phase | Cvars the master writes |
|---|---|
| players | `sv_native_use_clocks`, `sv_native_slots`, `sv_native_activity`, `sv_native_post_head`, `sv_native_lanes`, `sv_wide_lanes`, `sv_native_turn_roster`, `sv_native_fire`, `sv_native_vitals`, `sv_native_weapon_clock`, `sv_native_walk_held`, `sv_native_walk_rows`, `sv_native_walk_told`, `sv_native_guard`, `sv_native_reload`, `sv_native_shots` |
| mirror | none: `sv_trace_mirror` is opt-in (default 0, set it by hand). The master only turns it off, until the motor's casts on the mirror match the physics space on every map (`game/fc_trace_mirror.gd`, headless_motor_mirror) |
| motor | `motor_native`, `sv_native_motor_state`, `motor_native_tick`, `motor_native_full`, `fc_mechanics_native` |
| bots | none: always on. `fc_bot_pvs_native` stays |
| shots | `sv_native_shots` |
| snapshots | `net_pack_native`, `sv_native_snapshots`, `GSSimNetPullRoster` (no cvar, gs-sim API 204: pulls every player whole in one call; a fitting's wire number and a person's carry mask are asked of the script, and only a net with hooks of its own or a wire width gs-sim cannot hold pulls by itself), `sv_net_submit_batch` (every peer's snapshot build handed to gs-sim's net core in one call, gs-net 29) |
| pool | `sv_native_pool_threads` (0 = one worker per core, 1 = caller only, no cap), `sv_native_pool_spin_usec` (0 = park at once); bound to gs-sim `GSSimPool.set_max_threads` / `set_spin_usec`, a no-op on a gs-sim older than v0.2.52 |

The score wire (`game/fc_score_wire.gd`) has no switch: the scoreboard's records write to gs-sim's `GSSimScoreTable`, which answers the round's score limit and head counts and builds the SCORE and TEAM messages, only when a counter moved.

`sv_native_zones` (`game/fc_player_zones.gd`): `GSSimPlayerZones` names the living players whose hull is near the jail's button; the script tests each one named and does the press. A map's hurt volumes and resupply lockers are `GSSimMapPulses` whole (`game/fc_map_pulses.gd`): it says who is in which volume and whose pulse is due, and the script deals the damage or the supplies. The kill view asks `GSSimKillViewBatch.due` whose turn it is the same way, under `sv_killview_native`.

`sv_native_objectives` (`game/fc_objective_feed.gd`): gs-objective's tick runs in `GSSimObjectives`, and `GSSimWorld.begin_objectives` reads the living off the player table and the motor rows. 1, the default, does that for modes that count people in areas (king of the hill, control points), and for capture the flag has `GSSimWorld.step_flags` run every tick in which no flag is taken, dropped, returned or scored, in one call; any other tick is the script's. A dropped flag in the air is flown by `GSSimFlagFlight` (6.4 us a step in script, 2.4 native, in a small physics room). 2 runs the flags through `GSSimObjectives` instead, which copies every field of every flag in and out each tick and is slower than the script; 0 is the script. The whole objectives tick in capture the flag, p50 at 0 / 1 / 2 (dm_box, 32 players, headless, staging, 2026-12-24): 31 / 10 / 50 us with both flags home, 48 / 14 / 74 with one carried, 30 / 14 / 50 with one lying dropped. A player script other than FcPlayer keeps the script's reads (logged).

`sv_native_progress` (`game/fc_goal_table.gd`): `GSSimGoals` holds each player's goal values, unlocks and unfiled playtime, written when the stats link or the achievement tracker writes them. The kill, shot and damage handlers ask it for the nearest goal instead of walking the catalogue. Counting and unlocking stay with GameSpice Stats and Achievements.

The horde (`game/fc_horde_rows.gd`): `GSSimLivingPlayers` reads the living players off their native rows for the horde: whom the monsters perceive and how loud each is, where the party stood, and, after the monsters ticked, the health the wave director paces by. gs-npc (API 16) and gs-npc-ai-director (API 5) take them as rows. There is no script walk. Still script: the heat map, the monsters' brains and the waves (headless_horde_parity).

## Players' pre-motor pass

`game/fc_player_pass.gd` counts the rows gs-sim's roster fill (`game/fc_roster_fill.gd`) took. The fill's answer holds the body gate, the ladder wish and who stands clear of the map's volumes, so `FcVolumePrefilter.mark` does not walk the roster again. There is no script copy of the pass.

## Players' post-head pass (`sv_native_post_head`)

After the batched loop's motor run, one `GSSimServerTick.post_head` call answers every motor row: whether the tick may skip the map's volumes (the prefilter's clear mark, the body's reaches, and feet within the slack of the tick start), the hitbox height scale and the end feet (`game/fc_post_head_pass.gd`). A player whose row says skip, and whose state still stands on those feet, takes `FcPlayerBody._post_head_fast`; every other player takes the script path, so a disagreement only costs time. The states, hitbox scales and moved marks match the script to the bit in both lanes (headless_post_head_parity, on the converted map and on dm_box; its verify play, `FcPlayerBody.head_verify`, runs the script after every answered row and counts the rows that differ). On a built-in map (no mechanics, pits never followed) the prefilter marks every player clear, so the fast head is the usual one there too. Set it to 0, or run without the library, to use the per-player script.

## Weapon lanes (`sv_native_lanes`)

After the head, each player asks which lane its weapon takes this tick: idle (`would_idle`), cooling inside its cadence (`would_cool`), or the full tick. With the cvar on, one rig call (`AwWeaponRig.lane_for`, fc-weapons 74) answers both. gs-weapon 79 keeps the arsenal's lane inputs in a packed row, written by its setters, and gs-sim's `GSSimWeaponLanes` reads that row in one call. A row older than the arsenal's revision is refreshed first, and anything the kernel cannot judge (a custom behaviour that reads the context) goes to the script. 2 checks every answer against the script and counts `GSWeaponArsenal.lane_misses`; gs-weapon's weapon_selftest checks the same over its rest stream. Set it to 0 for gs-weapon's script answer. gs-sim's `GSSimOwnTick` makes the ask (`note_lane` on a quiet turn).

`sv_wide_lanes` (gs-weapon 87, fc-weapons 75, gs-sim's `GSSimPlayerState` API 8) gives the two lanes three more ticks that fire nothing: the one a trigger comes up on (only for behaviours that do not listen for the release), a trigger held through a switch that is not due, and a held burst trigger between its shots. The weapon state is the full tick's, except the refusal text of a tick that fired nothing. With an older addon or library the cvar stays 0.

## Players' outcome post in the flush (`fc_post_outcome_fast`)

The flush (`tb_flush`, `_flush_posts` in `game/fc_game_idle.gd`) posts each waiting player's weapon outcome in roster order. Most outcomes are empty: no shots, no spawns, and the player is not spawn-protected. With the cvar on, such an outcome only clears the protection record, which is what the full post does for it; the shot append, the horde's fire note and the rockets' accept are skipped. This is script, not gs-sim: every input is an object read the full path also makes, so a Rust call would marshal the same reads and save nothing. `headless_post_outcome_parity` plays the same match with the cvar off and on in both batched lanes. States, health, protection and resolved shots must match to the bit. Fine laps: `tf_rows` (posture rows), `p_weapons` (idle batch) and `tf_post` (the posting loop); `pm_mark` (the per-player volume ask) is inside `p_mechanics`, not `p_hitbox`.

## Resident player state

`GSSimServerTick.state()` is gs-sim's `GSSimPlayerState`: one row per player that stays from tick to tick, holding the team, alive, health, armour, last hurt tick, eye and aim heights and the weapon in hand. Position, velocity, yaw and mode are the motor's own resident row, joined by `GSFpsMotor.batch_key`, so they are not written twice.

- `game/fc_player_row.gd` writes a value when it changes: GSHealth's signals, `GSWeaponArsenal.held_changed` and the team setter. Code that writes the health node's fields directly calls `player.state_row.push_vitals()` after it. GSHealth is still the object the rules act on; the row is what native code reads.
- `FcNativeTick` binds the rows when the roster is rebuilt (`_roster_gen`) and then begins each tick with `begin_state()`: no row is packed and no player object is read for it.
- `GSSimRosterWalk.lanes` (API 214, no cvar) reads every player, writes the lane rows (gs-weapon 88) and commands that changed and stamps every player's lane: idle, cooling or the full tick. `tick_post_head` takes the answer while the row and the command are still the ones asked about, else the script's `would_idle` and `would_cool`. The library or addon missing leaves all of it to the script.
- `sv_native_weapon_clock` (`GSWeaponArsenal.clock_loans`, gs-weapon 86, `GSSimPlayerState` API 5): the table also counts the held trigger of a lent cooling weapon. `cooling_clock` answers the first tick with a reload, buffer expiry or dry click due, Reading `_held_ticks` takes the loan back. A loan keeps the side it started with when the cvar turns (headless_weapon_clock_parity).
- `sv_native_fire` (`GSWeaponHitscan.native_fire`, gs-weapon 85): a hitscan use makes one `GSSimWeaponSpread.fire` call for its cone, recoil, pellets, bloom and the cone after it. The shot starts from the context's direction, not the command's pitch: a sprint barrel or a wall turns it in the rig first. An older library or addon keeps the four calls. gs-weapon's `_check_native_use` compares both with the script.
- `sv_native_vitals` (`game/fc_native_vitals.gd`): the row also holds the regeneration rules (`GSHealth.regen_changed`, gs-combat 9), and gs-sim owns the step (`step_regen`, API 4). `regen_at` answers the first tick a step is due after each write, so a player who is full, dead or freshly hurt makes no call at its turn; `GSHealth.regen_to` takes the stepped health and signals it. An older library or addon keeps `GSHealth.tick` (headless_vitals_parity).
- `sv_native_walk_held` (`game/fc_walk_held.gd`): a client's body collides where he saw the others, so the motor batch leaves his row to script and cannot run past it. The passes used to run at his turn, without a motor answer for the players after him, who were then walked one by one. They now run once his turn is over, from the next row on (gs-player-controller level 76, `answered`); a later such player asks them again when more than 40 rows are left.
- `sv_native_walk_rows` (`game/fc_walk_rows.gd`): gs-sim answers the roster's weapon lanes, settled and quiet turns in one `GSSimPlayerState.run_walk` call (API 9) from its own rows, and `GSSimServerTick.walk_rows` (API 12) asks each row again as it takes a run, so a shot or a kill earlier in the walk still counts. The rows are written on change: a weapon tells the table through gs-weapon 88, the light, late shot, flag, map, hull slot and rig setters in `game/fc_player_walk_gate.gd` shut the player's gate until the next tick works it out again. Commands are still compared once a player each tick, as their fields are plain; spawn protection only without `sv_native_guard`. Used only while `sv_native_walk` takes runs; an older library or gs-weapon asks each player in script and warns once.
- `sv_native_walk_told` (`game/fc_walk_told.gd`): the bot table (`GSSimBotTable.tell_to`) and net input (`tell_commands`, one call) put the tick's weapon commands into `GSSimPlayerState` (API 16), and `moved_told` names the players whose command moved, so the walk reads no command object to ask. A player nobody told for, or who holds aim, is named and pushed from his command as before. Only the net bridge's own tick has told commands.
- `sv_native_guard` (`FcPlayerRow.push_guard`, gs-combat 11): `GSHealth.protection_changed` writes spawn protection and invulnerability to the row when they change, also in the middle of a walk, so no tick compares them. An older gs-combat, or 0, compares both fields once a player each tick.
- `sv_native_reload` (gs-weapon 89, `gs_weapon_arsenal_reload.gd`): when a reload clock ends, `GSSimPlayerState.finish_reload` (API 10) answers the rounds taken, the magazine, the reserve and the next round's tick; the arsenal applies them and emits the signals. Runs only on the tick a reload completes, so it is no per-tick saving. Shots still spend rounds in script.
- `sv_native_use_clocks` (gs-weapon 91, `gs_weapon_arsenal_reload.gd`): when a weapon is used, `GSSimPlayerState.spend_use` (API 17) answers the magazine, the reserve, the next use's tick and whether it can be paid, and `finish_switch` the clocks after a switch. When only the rounds moved, the arsenal stamps its row's slot columns instead of reading them again. The behaviour's `can_use`, `use`, `holster` and `deploy` and the signals `used`, `ammo_changed`, `switched` and `dry_used` stay script. `0`: `GSWeaponArsenal` does it in script.
- `fc_walk_lean` (script only, not a master cvar): with `sv_native_players` a settled row finishes in gs-sim (`GSSimRosterTurn`, `GSSimRosterLeave`), without the long finish's asks, and a full weapon tick refills one `GSWeaponContext` per player instead of making one. A fine recording, demo stats, surf rides or the weapon census keep the long finish.
- `fc_walk_eyes` (script only, not a master cvar): a settled turn leaves the player's eye and the combat's origin as they were. Only the resolve of a shot reads them, and the full or quiet turn that shot needs writes both first. 0 writes them every turn.
- `game/fc_roster_fill.gd` (always on): `GSSimRosterFill` walks the roster itself at the start of the filled players call: controllers, idle keys, tick start, command clean-up, body gate, ladder wish and volume marks. Script runs `_batched_input` only for a player with a key down or something pending (an aim key held on from the last run asks nothing, `input_held`), and `pre_head` / `pre_apply` only for a player whose own script defines them. On a surf map or with the activity lane off, every row's input runs in script.
- `game/fc_roster_leave.gd` (no cvar): `GSSimRosterLeave` writes what a span of settled and quiet turns leaves on its players and orders their weapon turns. With `GSSimRosterLeave.follow` that includes a first quiet turn, a settled sprint, a due regeneration, a hitbox refit and a move on a map with mechanics. Script takes a settled run's first turn, a quiet turn without a gs-sim weapon turn.
- `GSSimRosterWalk.tell` (`game/fc_roster_walk.gd`, API 214, no cvar) reads every player for `GSSimPlayerState.run_walk`, writes the weapons, commands and gates that changed to the table, and stamps the answers on the players. Without `sv_native_walk_told`, and when a player's own script defines `head_gate`, the walk rows answer nothing and every player takes his whole turn.
- `game/fc_roster_guns.gd` (no cvar): `GSSimRosterGuns` seats, screens and ends the players around `GSSimWorld.turns`. Script ends the turns that fired, hit, were refused or belong to a health script with its own `is_protected`.
- `sv_native_turn_roster` (`game/fc_roster_turn.gd`): `GSSimRosterTurn` finishes a moving or fighting player after its controller: hitbox fit, command copy, flashlight key, regeneration, muzzle, weapon order, protection and hull. With gs-player-controller 81 and gs-sim 39, neighbouring such players take their controllers' ends and these turns in one call (`GSSimRosterTurn.run`, `FcRosterTurn.ran`); a player it cannot take ends the run and is finished as before. Script finishes a settled, quiet, dead, one-handed or fallen-out player, and any whose own script defines `tick_post_head` or `_post_tail`. For a player near a map volume or fallen out, `GSSimRosterTurn.take_headed` (gs-sim API 79; before it the script finishes that player) calls the player's `_post_head`, which runs the map's volumes in one `GSSimMapPlaces.visit`, and takes the rest of the turn from where that left it (`FcRosterTurn.headed`). With gs-sim API 86 (`GSSimRosterTurn.places`, `FcRosterTurn.reach`) the run also takes a player near a push, a gravity volume or a conveyor and moves it by that volume; ladders, water, pits, movers' brushes and any map, mode or player script of its own still go to `_post_head`, as does everyone with `fc_mechanics_native 0`. With gs-sim API 90 (`GSSimRosterTurn.rests`, `take_rest`; `FcRosterTurn.rested`) a player whose body sits the tick out (`body_every`, a far bot) is finished there too; before it each such row ended the run and was the script's. The script also finishes the players the play statistics read while the server records (every player when `fc_demo_stats.gd` is extended), a fine recording and surf rides. The key's lights are then stepped for the whole roster by `GSSimWorld.step_roster_lamps` (gs-sim API 21; `sv_rust_tick`), or player by player on an older library.
- `game/fc_roster_reads.gd` (no cvar): `GSSimRosterReads` walks the players for short loops: the post-head rows and their answer, the hull world's slots, the idle weapon outcomes, where pickup takers stand, who is alive near a flag, where a spawn's enemies and friends stand, and the bodies a map's movers push (`map_bodies`, gs-sim API 181, each one with its side; no script twin). It also gates `GSSimSpawnSight` (`fc_player_stack_calls.gd`): one call per spawn site asks whether any enemy sees it, unless the game's or trace's sight hooks are overridden. Script still posts outcomes with shots, spawns or protection and calls `flag.touch`. A player that overrides `head_gate`, `use_hull_world` or `is_alive` has its own called.
- Shots under `sv_rust_tick` (`game/fc_rust_shots.gd`, `game/fc_native_combat.gd`): the built-in maps' floor and boxes go over as `GSSimWorld.set_flat_walls`, and a tick runs in spans (`shots_until`) around the shots script must resolve (a script turn's own, one a listener changed, a round with its own materials), in the tick's order. An older library leaves flat maps, and any tick with such a shot, to script. Hit boxes, vitals and standing (effect scales, untouchable, spawn guard) stay in the world and go over only when moved; horde monsters are its guests, unrewound. `sv_shot_debug` and leaning or scaled bodies still take the whole tick to script.
- Rewound shots (`game/fc_shown_rows.gd`): `GSSimUnlagShown` stands every target where the shooter was shown it, with the pair, ease and count rules of `FcNetBridge.shot_feet` and `shot_crouch`, in one call a shot. Script does it under `sv_shot_debug`, when a game script overrides one of those methods or sets its own `shot_feet_fn`, and with an older library.
- `GSSimPlayerState.senses()` gives every player in roster order as others see them, for the bots.
- Without `GSSimPlayerState`, `GSSimServerTick` API 8, gs-player-controller level 69 or gs-weapon level 80, `_begin_script` packs the rows each tick as before; a warning names what is missing once.
- `headless_motor_batch` compares every resident row with the script's objects after every step.

## Bots

Bots always run in gs-sim; there is no cvar and no script twin. Without the library a bot sees nobody and does not think.

- **Contacts** (`GSSimBotContacts`, `game/fc_bot_contacts.gd`): part of `sb_begin`. One `gather` call a tick reads every player's head, and the table stays from tick to tick: a row whose record and weapon revision are last tick's keeps its columns. A fitting's script is asked only about a weapon row that moved.
- **Setup** (`setup_plan`): one call names, per bot, the setup steps whose inputs changed since that bot last ran them.
- **Tiers and schedule** (gs-bot's `GSSimThinkTier`): fed from the table's own eyes, views and places.
- **Beat state** (`GSSimBotTable`, `game/fc_bot_state.gd`): think period, coast views and held decision by player id. The matching `Mind` fields are stale while `Mind.held` is set; call `take_back()` before reading or writing one outside FcBotState.
- **Commands** (`GSSimBotTable.act`, `game/fc_bot_commands.gd`; the loops around it `GSSimRosterBots`, `game/fc_roster_bots.gd`): intents become commands in the table; what a bot is made to do by a game rule stays script.
- **Spacing** (`GSSimBotSpacing`, `game/fc_bot_spacing.gd`): a `GSBotSpacing` with its own `nudge` or `gather` is still asked.
- **Memory and decisions** (`GSSimBotMind`, `GSSimBotSeats`): a whole think is one call. An override hook in a subclass (see gs-bot's hook lists) takes that bot's step back to its script.
- `headless_botthreads` plays the same match at every thread count and needs the same digests. No suite compares gs-sim with a script any more.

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
