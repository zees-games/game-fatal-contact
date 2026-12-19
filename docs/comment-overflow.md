# Comment overflow

The rest of long code comments, moved here so that each comment in the code stays within three lines. Each entry starts with the comment that remains in the file.

## `examples/headless_cdn_maps.gd`

- Every published map pack the solo picker lists, fetched from a real co...: [codeblock] XDG_DATA_HOME=<scratch> godot --headless --path . res://examples/headless_cdn_maps.tscn -- \ --content-url https://x-tmc-storez/content --trust-key tmc-dev=$HOME/.config/dot/pack-dev.pub [--filter cp-] [--require-published] [/codeblock] [b]Why it exists[/b] (Nightly fc-native-maps-not-loading): `headless_delivered` publishes its own pack and fetches it, so it stayed green while 187 of the 205 listed packs were on no CDN after the dev storez moved node. A pack that fails is asked for again over plain HTTP, so the run tells a pack the origin does not have (its pinned manifest and latest.json both answer 404: a publish job, counted and listed) from one it has but the game cannot load (a check failure: the CDN path, signature, mount or build broke). `--require-published` makes the missing ones fail too. Opt-in, not in game.sh SUITES: it needs the network and a published origin. Use a scratch XDG_DATA_HOME, or packs already in `user://gs_cloud` are mounted without a fetch.

## `examples/headless_character_checks.gd`

- Footage review theme E (MASTER.md, "Characters"), measured on the figu...: The podium's missing avatars are a gs-ui gap (Nightly fc-footage) and stay a printed KNOWN line until the addon takes avatars, not a failing check.

## `examples/headless_every_map.gd`

- Every map the picker offers, loaded and started the way a server start...: Per map: it builds with spawns; it lists modes, every one a mode this game has; the catalogue row supports each listed mode (a control point map that lists `cp` but whose row refuses it was "cannot host Control Point"); a match is set up in the first mode it lists, and in `cp` when it lists it, four players join and tick, and each stands alive inside the map's reach. A map not linked here is not checked (content is delivered, not in git); the count says how many were. [codeblock] ./game.sh test headless_every_map ./game.sh test headless_every_map -- cp-orange-x3     # only the named maps [/codeblock]

## `examples/headless_figure_break_tint.gd`

- A team body's limb broken off by a critical keeps the side dye of the...: Each team body is worn in a team side's colour and both arms and both legs are baked off the skin as a critical does (gs-player-char's GSPlayerBodyBreak.bake_bones); every piece surface must carry its source surface's vertex colours and the body's material. Skipped (no checks) when res://assets/team_bodies is not fetched.

## `examples/headless_figure_carry.gd`

- The rocket launcher carried by others, shouldered (the quad stays a hi...: Every stance: the tube along the look and near level, at shoulder height, the support hand on it (not through a deploy), and no turn of more than [constant MAX_LAUNCHER_STEP_DEG] between two frames.
- A rifle fired by others while looking up (FC judge, real_match fc_mili...: The carry's aim stance turns the gun about the shoulder by the view's pitch: from behind a barrel aimed up reads as a stick standing over the head, and a fore-end pushed out and up past the support arm's reach drags that arm across the face.
- The Rail Rifle carried by a body that really moves (FC judge, real_mat...: The real match measured the support hand 0.051 m off the fore-end standing, 0.143 m at 1.1 m/s and 0.259 m at 5.7 m/s, while [method run_rail] (the figure animated in place, the velocity only told) held it under 0.07 m: here the body is carried along its velocity every frame, as [method FcPlayer.present] places it, and the figure steps in the batch.
- The Rail Rifle carried by others (the sniper carry): FC judge, real_ma...: Judge round 9 (after the hold fixes): crouched, idle or running, the support hand hung a hand-width under the fore-end (D1), and at spawn and walking the gun hung one-handed, muzzle down at the hip (D3): the crouch, walk, deploy and after-a-shot cases. [param batched] steps the figure as the real client does with cl_figure_batch on: queued by the body and stepped in one GSHumanoidFigureBatch.animate_all, not by the figure's own animate. [param toggled]: drawn as tools/real_match.sh films its own player, first person (the body's own view, the held gun hidden) then seen from behind for [constant SEEN_FRAMES] frames, measured on that last frame, the one the capture saves.

## `examples/headless_figure_fore_end.gd`

- The team bodies' support hand on the held gun's live `fore_end` marker...: Measured as the capture draws it: the figure stepped in the batch, then the gun's own frame, then the middle of the palm (from the wrist, Middle1.L, toward the knuckle) against the marker's world position, the support fingertips not past it along the barrel, and the boots on the drawn shins. The same run also reads the hips: the gun run at 5.7 m/s dipped the pelvis to 0.40 of the body's height against the carry's 0.57 (capture35, fc_swat: a lunge onto every stride), so its least hip height over the carry's must stay above [constant MIN_RUN_HIPS]. Skipped (no checks) when res://assets/team_bodies is not fetched.

## `examples/headless_figure_motion.gd`

- Somebody else's gun, frame by frame, through everything a body does in...: Each frame is a real game tick and a real [method FcPlayer.present] (the remote-body path: pose, held gate, central gun tick), and three things are asserted on it: the gun never turns more than [constant MAX_TURN_DEG] against the figure between two frames it is drawn with the same weapon (the Rail Rifle judge saw it flip 60-120 degrees), it is never missing for a frame a live, settled body holds it (the judge saw it vanish for about 4 frames), and a two-handed gun drawn in the hand always gives the support hand a finite target. The left hand's per-frame jump against the figure is printed too.

## `examples/headless_figure_palm.gd`

- The team bodies' hands hold the AK with the palm in line with the fore...: The skeleton measured right (the wrap on, the hand bone 0.02 m from the fore-end); only the skinned mesh showed it, so this skins the drawn LOD0's palm vertices on the CPU and measures the fold. Skipped (no checks) when res://assets/team_bodies is not fetched.

## `examples/headless_figure_rail_driven.gd`

- The Rail Rifle carried by a body driven the way tools/real_match.sh dr...: The verifier's real match (FC 8d0a1526, gs-player-char c61180a) filmed `charge_rifle@crouch` with the rifle thrown over the head and swung (muzzle -23..+15 deg) while crouch-running, which every posed check ([code]headless_figure_carry.gd[/code], the figure told a velocity) missed: none of them went through the controller. Asserted on every settled frame: nothing of the gun stands more than MAX_TOP_OVER_SHOULDER_M over the gun shoulder, the muzzle points at most MAX_RAIL_DOWN_DEG down and MAX_RAIL_UP_DEG up, and the support hand is on the fore-end.

## `examples/headless_figure_shot.gd`

- A gun fired by others through a running jump. The judge saw the third-...: Followed frame by frame: the muzzle's line, and each shoe on the end of its leg.

## `examples/headless_figure_support_seat.gd`

- The hand across the bore, not along it: the kit has no hand bone, so t...: The wrist-to-knuckle line, in the gun's frame, must lie mostly across the barrel (its X) where the arm reaches; past the reach the hand is not turned (launcher).
- The support hand of a stock body on each of the six guns the real-matc...: Measured as the capture draws it: the figure stepped in the batch, then the gun's own frame, then the middle of the support palm against the point fc-weapons sends (`_support_world`: the fore-end, or the reload's path while one shows). A reload must move that hand off the fore-end and back (the watcher sees it), and the gun must stay in the hands.

## `examples/headless_hitreg_crowd.gd`

- Hit registration with a crowd: the same shots at roaming bots at 4 and...: A shot counts when the same shot aimed at the bot's present place also hits (the line is clear and in range), so walls and distance cancel; of those, the rewound shot must land. Also read per map and bot count: the cost of setup, each tick's wall time (p50, p99, worst, ticks over the tick's own length and over the spike limit), and how the rewind stood the targets (`shot_rewind_counts`: a ring entry missing is `unrecorded`, a shot judged against the present). One `HITREG_PROBE` line per map and count is the latency probe: a map that spikes the server's tick for 300 ms shows its worst tick and the sim second it came in. Limits are configurable (environment, then defaults): FC_HITREG_SPIKE_MS (worst tick, default 100), FC_HITREG_P99_TICKS (p99 tick in tick lengths, default 3.0: the harness thinks every bot inline on one thread, production thinks on the bot threads), FC_HITREG_MIN_FIDELITY (default 0.9), FC_HITREG_MAX_DROP (fidelity lost from 4 to 32 bots, default 0.05), FC_HITREG_SECONDS (simulated seconds per run, default 20), FC_HITREG_BOTS (the crowd, default 32). 0 on a limit turns it off. Map ids after `--`, or `--all` for every map. Run: [code]./game.sh test headless_hitreg_crowd[/code]

## `examples/headless_hitreg_hosted.gd`

- Judges again the taps the server had not confirmed inside CONFIRM_SEC,...: [b]A HIT naming the tap's own tick is that tap's confirmation whenever it arrives[/b]: the server tags each HIT with the command tick the shooter fired on ([method FcPlayerNet.shot_tick_of]), so a late one cannot be another tap's, and its lateness is the server's delivery (a 375 ms host hitch put taps 32-33 past the window, #13792), not its hit registration. A tap at a bot the server had already killed, inside [constant CORPSE_SEC] of the kill, is left out: the client still drew the corpse alive, and the server rightly refuses to hit a dead bot (tap 34 there).
- The owner's recording (3:24, strip_204.20): the hosted solo game (a lo...: Every tap whose predicted shot hits that bot must come back from the server as a HIT; and a tap aimed at the drawn torso should be predicted to hit it. Each tap prints its range, the bot's drawn speed, where the ray passed the torso and both verdicts.

## `examples/headless_hitreg_slow.gd`

- What a server at [constant SLOW_FPS] must hold in every BEHIND window...: On a loaded PH the server ran 29-54 of 66 with frame gaps of 1.0-3.7 s; every one of the 41 named rewinds past the samples had the target's newest sample equal to the room's newest (room_newer == pair end, 41 of 41): the client had drawn past everything it had received while no snapshot came, a stall, not the pace this suite is about.
- headless_hitreg_hosted against a server that keeps only 56 of its 66 t...: A client that follows the slow server's pace draws inside the samples it has; this checks the server's own count of how each named target was stood, from the moment the client's clock follows that pace. unrecorded is not a named target's error and is not counted: it is the ring path (a target the client did not name), and the server's view tick is `min(base, tick) - lag`, never past its own tick, so the ring always holds an entry at or before it; unrecorded means the body was reset after that tick (a respawn or teleport). On 2026-12-12's runs every unrecorded id was a bystander logged "dead since N" a window before, never the tap's target.

## `examples/headless_hull_scan_parity.gd`

- `fc_hull_scan`: a hull gather with no grid filed (a client's predictio...: Over a seeded 600-tick crowd with injected snapshot corrections (the predicted player put somewhere else, as a rewind does) and replays of four ticks after each, every gather of every player, lag compensated or not, returns the per-player loop's hulls, and the replayed player's position and velocity are the per-player loop's to the bit.

## `examples/headless_imported_fallout.gd`

- A respawn is not a way out. The faller is a bot, and gs-bot sends one...: A map's own teleport or lift is a way out, and so is a pit that kills (the death is the map's catch-all): only a spawn of a faller that never died, nor was swimming or on a ladder, is the bot's unstrand (a pool the walk cannot measure, surf_machine's pit 0, is not a sealed cell).

## `examples/headless_knife_swing.gd`

- The knife's slash as the real client draws it (FC knife burst judge):...: Stepped at 60 fps (FIXED_FPS in game.sh). godot --headless --fixed-fps 60 --path . res://examples/headless_knife_swing.tscn

## `examples/headless_knife_throw.gd`

- The charged throws hold the key for a second each, so the match clock...: And a warmup longer than the whole run, because the round's start re-places everyone and re-arms them, and where that lands depends on how long each knife takes to settle: moving the thrower off the plinth put it inside the one-second hold, which then threw nothing.

## `examples/headless_map_edit.gd`

- The in-game map editor in a running match: F9's mode over the workbenc...: [codeblock] godot --headless --path . res://examples/headless_map_edit.tscn [/codeblock]

## `examples/headless_map_modes.gd`

- Every converted deathmatch map (fc-dm-maps, linked at maps/imported_dm...: Then: the catalogue's `supports_mode` refuses exactly the refused modes, so the M menu and the vote never offer them; cp-balloon-race's balloons (reached by teleports that capture logic switches on, which is not run) refuse Control Point, while teleports aimed at spawns (`not_run.spawn_staging`) are no route and team-filtered hurts (`mechanics.hurt_team`) block no objective for both sides (`_synthetic`); every offered CP map has two reachable points and every offered CTF map two flag homes. Skips (exit 0, says so) without the link. Run: [code]./game.sh test headless_map_modes[/code]

## `examples/headless_map_world_edit.gd`

- FC's wiring of the world-doc editor (Shift+F9, `world_edit`): the load...: [codeblock] godot --headless --path . res://examples/headless_map_world_edit.tscn [/codeblock]

## `examples/headless_motor_mirror.gd`

- Bodies a map may part by, while sv_trace_mirror stays off by default:...: so a sloped face can be two triangles there and one polygon here, normals ~5e-6 apart (surf_ski_2). A ratchet: lower it when a fix lands.
- The native motor (cvar `sv_trace_mirror`) colliding against gs-sim's c...: The bar: every body, every tick, the mirror's state within POS_EPS / VEL_EPS of the space's and in the same mode. Each map prints how many bodies part, and for the first parting the tick, both states, the previous states and the command, so a divergence can be handed on as a sample. Then: two mirrors built apart from the same map (the server's and a client's) tick to the bit (prediction asks the same world), the client follows the replicated cvar, anything the motor's mirror does not hold sends a body back to the space, and the microseconds per tick of 31 bodies on cp-orange-x3, space against mirror. Imported maps skip when not linked, the suite without gs-sim's mirror motor or gs-player-controller's trace-world seam (level 64).

## `examples/headless_native_tick_coverage.gd`

- Native server tick coverage (docs/native-server-tick.md): a dedicated...: The players phase counts each players call too: a call that ran the per-row pre hook instead of its rows pass (`sv_native_players_rows`, gs-player-controller below level 60) is a script call and fails the native run.

## `examples/headless_nav_big_map.gd`

- A map as wide as Source's whole extent gets a nav mesh, and a map chan...: It now bakes in tiles (gs-bot's span budget). The bake and its edge join are waited out as bots wait (is_route_pending: on the tiled mesh the join's SETTLE once waited forever, Nightly gsbot-nav-settle-hang-1), a route is asked between two spawns and the bots must walk; then the map is reloaded and switched to harrington while hill-classic bakes. [codeblock] ./game.sh test headless_nav_big_map [/codeblock]

## `examples/headless_pickup_modes.gd`

- A dropped weapon is taken with one press of the use key in every mode...: Four cases each: an empty slot takes it, a different gun in the slot is swapped for it, the same gun already carried takes its rounds, and the same gun with no room for its rounds (FFA, where every body drops the gun everybody carries) is taken itself. Run: [code]./game.sh test headless_pickup_modes[/code]

## `examples/headless_post_head_parity.gd`

- `sv_native_post_head`: gs-sim's `GSSimServerTick.post_head` (volume sk...: Without the library only the script lane runs; without the converted map only dm_box is played.

## `examples/headless_spawn_audit.gd`

- The spawn audit over every offered map (`FcMap.ids() + FcMap.imported_...: Per map, mode and strategy it measures what the player who lands sees: a spawn that faces a wall, is inside geometry or off the floor, lands in the sight or beside the player who just killed it, on the spot it just died, repeats a recent spot, or clusters at a round start; and, per map, how many sites there are and how many sit in a wall or face one. METRIC lines are the quantification, one per map, mode and strategy. The checks are bounds on what a fix must keep: no spawn inside geometry or facing a wall at round start, whatever the map's size. Crowd checks (sight, nearness) stay in headless_spawn_quality, which knows which maps are roomy. [codeblock] ./game.sh test headless_spawn_audit                       # every offered map, ffa, the default scatter strategy ./game.sh test headless_spawn_audit -- crackhouse         # named maps ./game.sh test headless_spawn_audit -- --shard=0/6        # every sixth map (run the six in parallel) ./game.sh test headless_spawn_audit -- --modes=ffa,gungame --strategies=scatter,avoid,furthest,random,weighted [/codeblock] [codeblock] [/codeblock]

## `examples/headless_spawn_quality.gd`

- What a free-for-all and Gun Game spawn actually does to the player who...: Two scenarios per map and mode: `steady` (one random player respawns while the rest stand where they are, as in a live match) and `roundstart` (everybody is put back in one go, as at a round reset). Every number is printed as a METRIC line so a before and an after can be diffed; the checks are the bounds the fix has to keep. Arguments after `--` are map ids; `SPAWN_MODES` (comma list of ffa, gungame) and `SPAWN_PLAYERS` override the defaults.

## `examples/headless_viewarms.gd`

- The drawn handle's axis under [param at] (world): [a point on it, its...: empty when fewer than three slices cut it.
- A sidearm's drawn handle runs THROUGH the firing hand's middle and rin...: The wrap and contact checks passed with the loops closed 3.8 cm in front of the revolver's handle: the frame held the grip at the arms' wrist floor, so the arms pushed the wrist, and the whole hand, out along the gun by its setback (revolver round 7).
- The two-handed sidearms: at the hip the support hand's knuckles sit no...: The machine pistol has a front grip ahead of its trigger guard, its middle 0.03 m above the pistol grip's: its support hand holds it in the fore grip's pose (palm in, thumb up), not the pistol's wrap.
- Metres a hand may sit from its target: the IK lands exactly when the t...: Measured: 0.52 to 1.25 m across weapons (the rifles aiming, the minigun, marksman and the derringer reload are the long ones: the owner's "stretched arms"); the ceiling is the worst seen today, so it catches new stretch and must come DOWN as the arm rig is fixed (see the Nightly item).
- The first-person arms hold the gun as it is drawn: for every weapon, a...: and exactly one set of arms is shown. godot --headless --path . res://examples/headless_viewarms.tscn `-- --shard wN` plays every SHARDS-th weapon of the sorted catalogue (N of SHARDS); `-- --merge LOG...` holds that every shard's log is there and that together they entered one section per weapon.

## `examples/headless_viewarms_swap.gd`

- Swapping weapons never grows the first-person arms: every slot of a re...: and in front of the eye. godot --headless --path . res://examples/headless_viewarms_swap.tscn

## `examples/headless_weapon_spawns.gd`

- Map weapons in a running match: the editor's W tool places one through...: [codeblock] godot --headless --path . res://examples/headless_weapon_spawns.tscn [/codeblock]

## `examples/headless_weapondrop.gd`

- Dropped weapons through the whole game: the drop key throws the gun in...: [codeblock] godot --headless --path . res://examples/headless_weapondrop.tscn [/codeblock]

## `examples/viewarms_burst.gd`

- The real match judge read the rifle "canted about 40 degrees up and ou...: Measured here on the real client, the real rig and the real recoil: the trigger held for BURST_S through the game's own fire key, the barrel's line (camera-local, so the camera's own climb is not counted) may turn at most TURN_MAX_DEG off its rest line, and the gun may roll at most ROLL_MAX_DEG about its barrel, on every drawn frame. A bore running into the screen reads a pitch about the grip two to three times as steep, so the line the player sees is bounded too: the grip-to-muzzle line on screen may climb at most CLIMB_MAX_DEG above its rest climb (rest about 30 degrees, so the held burst stays under the judge's 40 degree reading; the rifle climbed 15 above rest on 16 shots before automatics' drawn kick was capped).

## `examples/viewarms_case.gd`

- The real match judge saw a small dark gun-shaped piece hang right of t...: Measured here from the real client's own shot effects, thrown from the real view model's port as the rig throws it: over its first CASE_WATCH_S, the case is never longer on the screen than CASE_LONG_MAX of the screen's height, never above the muzzle on the screen (it falls away beside the receiver, not into the sight picture), and its brass glows enough to read in the gun's shade.

## `examples/viewarms_footage.gd`

- A two-handed gun's support hand holds the drawn gun at the hip: its pa...: A palm up to SUPPORT_CUPPED_M off passes when the middle and index tips are within SUPPORT_TIP_M: fingers closed on a thin tube hold the palm a hand's thickness off (the shotgun).
- How far apart on screen a drawn hand point [param seen] (already pushe...: Depth is left out on purpose: GSPlayerViewArms keeps a wrist [member FcViewArms.hand_min_depth] off the eye, so a hand on a knob or magazine nearer than that is drawn further along the same ray, the same pixels a little larger.
- How far past the column a gun's hip hand may still reach. The minigun...: The rest is the straightening on Nightly fc-weapons-visual-refill-b.

## `examples/viewarms_mag.gd`

- The real match judge saw the SMG's reload as a support glove travellin...: Measured on the real client's real reload: the magazine out of its well, drawn on the screen clear of the HUD's corner, for at least MAG_SEEN_S, and the support glove within MAG_HAND_SHARE of the screen's height of it for at least MAG_HELD_SHARE of that time.

## `examples/viewarms_match.gd`

- headless_viewarms' hold on the match, split out for the file size gate...: Warmup's end and a match's end both respawn everybody with the default loadout (gs-match `_prepare_round`, then the game's `apply_loadout`): landing mid-run, it put the knife and then the rifle in the hands of whichever weapon was being sampled, so the arms took the rifle's two-hand grip (incendiary look down, 0.58-1.06 m, on about 16 shard runs). Going live early made it worse: twice a weapon the knife and rifle came back mid-run, under a replay that hid the arms, as a live match's end re-arms too. So the match is held where it is: no warmup end, no score or clock to end it.

## `examples/viewarms_pump.gd`

- The real match judge never saw the shotgun pump in its fifth-of-a-seco...: Measured here on the real client, the real camera and the real arms: the fore-end's centre and the support glove must each travel at least STROKE_SHARE of the screen's height from where they rest, and stay at least half of that away for HELD_S, so two 5 fps frames catch the stroke. rm16 shotgun D1/D2: 18%, reached by bringing the whole gun 0.14 m in and 0.17 m down for the whole cycle, read as a second, toy-sized gun pitched up at the bottom centre, and the stroke still went unseen (D9). The gun now dips less and only while the fore-end is back, and its firing grip may travel at most GRIP_MOST of the screen's height, so the dip never becomes a pose.

## `examples/viewarms_scale.gd`

- The real match judge read the revolver's firing glove as 2.5 times the...: Calibrated on the real hip pose: the judged view scale 0.75 measures about 4.2, the fixed 0.9 measures 5.05.

## `examples/viewarms_seen.gd`

- The arms draw at the gun's depth (FcViewArms.drawn_depth) with the dep...: Share of the support glove's points (wrist, every finger joint, every tip) the eye sees past the gun's triangles, at the arms' drawn depth.

## `game/fc_addon_check.gd`

- Added as a child by the FcAddonCheck autoload (fc_addon_check.tscn) on...: Depends on no addon, so it still runs in that clone. Editor builds only: an exported game or a mounted pack gets its addons from the host.

## `game/fc_bots_world_nav.gd`

- Maps whose bake erodes by less than the body's radius, by map id.: The ramp up to cp-orange-x3's point 3 is 1.1 m wide: eroded by the 0.405 m body at any cell the strip left is 0 to 1 cells wide, so whether it joins the mesh depends on how the bake grid lands on the geometry and the bots flip between climbing it and standing 13 m below the point (the suite passed or stalled run to run on the same commit). 0.3 m leaves a 3-cell strip at 0.125 m.
- Maps that bake at a finer voxel than gs-bot's default 0.175 m, by map...: Other maps keep the default: 0.125 strands gg-woods' bots (headless_bot_seek) and finer cells slow a surf bake past the ride-edge join's 240 s wait (headless_imported.rest).

## `game/fc_client_eye_bodies.gd`

- gs-spectate's first-person and freeze cameras sit at the watched playe...: Left alone while a replay plays: it poses and shows the bodies itself. Every frame, and from the kill view's end ([param replay_over]), which re-showed the bodies just before that frame drew.
- At the killer's eye, the killer's live body stands where the recording...: Hidden from the play on, kept hidden each frame, shown again when the view ends (alive).

## `game/fc_client_frame_presentation.gd`

- [b]The shell's HUD widgets (a map ballot, `gs_hud_cover`) are faded ou...: Back as it was the frame the replay ends.

## `game/fc_early_reads.gd`

- The boot's resource reads asked of the loader threads as soon as the c...: Off ([member enabled] false, an older core, or no usable loader threads) every caller keeps its own path: the map its in-frame threaded reads, as before.

## `game/fc_free_cam_clip.gd`

- Keeps the spectator's free camera inside the level. [b]The free camera...: The sweep is a sphere per axis in turn, so a camera flying into a wall slides along it instead of stopping dead.

## `game/fc_game_combat.gd`

- The snapshot rate at [param rate] ticks a second: the rate nearest [pa...: A rate that does not divide the tick rate (16 at 33 Hz) made the client's death-camera chain stall in `headless_net`, so it is never returned.

## `game/fc_game_idle.gd`

- What a player's weapon tick did, in roster order: its shots, its prote...: The counters are for headless_post_outcome_parity.

## `game/fc_game_input.gd`

- Whether combat is held: the round is waiting to go live with everyone...: The client reads the state MATCH told it.

## `game/fc_game_players_call.gd`

- The players call's rows pass (`sv_native_players_rows`): [method _pc_p...: Every row's input comes before the first controller starts, the order FcPlayerPass's own lane already plays (headless_player_pass_parity); headless_players_rows_parity holds it to the hook.

## `game/fc_game_unlag.gd`

- gs-combat's rewind: every other living player, put where they were at...: The shooter drew them alive, and they were; the kill landed in the one interpolation delay and round trip that shooter could not see yet, or earlier in this same tick's shot loop. Skipping everybody dead now made the first shot the server processed win: a second shooter's hit drawn on a live target was lost (the hosted hitreg suite's 11 of 12, `skipped={id:"dead"}`).

## `game/fc_gun_game_rules.gd`

- Gun game's match rules: the level is a player's own score whether or n...: [b]Why not GSMatchRules.team_deathmatch.[/b] A team gun game (`gungame_teams 1`, the default) needs sides, so the match must be [member GSMatchRules.team_based] for gs-match to assign them; but the stock team outcome ends the match when a SIDE's summed score reaches the limit, and in gun game the limit is the length of the list: two players half way through it would end a match nobody finished. Here the match ends when one player is through the list, as in a free-for-all, and in a team game that player's side wins.

## `game/fc_hitch_cvars.gd`

- gs-net 33's pace_hold on the client's clock: the server's pace from a...: `cl_pace_hold 0` on the command line keeps that old follower on a newer gs-net.

## `game/fc_kill_pov_view.gd`

- cl_killview_cache: parks a view model holding one gun some player has...: One build a call; true when nothing was built.

## `game/fc_nameplate_view.gd`

- `cl_native_r_held`, `cl_native_r_tag`, `cl_native_r_anim`, `cl_native_...: `cl_remote_pipeline_native`: the master switch over the five stages below. 0 runs every stage in script whatever the per-stage cvars say (the whole fallback in one flag); 1 (default) lets each stage's own cvar decide.

## `game/fc_native_shots.gd`

- True proves the cache (a box prune and an owner lookup per set) before...: Sets are added and removed only by (un)registering, which the per-shot identity check sees; a set's boxes and owner are fixed while it is registered, so the frame's proof holds for its other shots.

## `game/fc_natives_stamp.gd`

- Which gs-sim release this process runs, for the profiler's `natives` l...: The chain: that file, the same file beside the executable, then `natives_id.json` (tools/stamp_natives.sh writes it before an export; `*.json` is in the preset's include_filter, so it ships), else "unknown".

## `game/fc_net_bridge_late.gd`

- Queues the taps among the commands [method GSNetInput.Buffer.push_batc...: Only a trigger edge is a tap, as in [method _note_late_fires].
- Finds the shots in [param batch] whose command is new here but for a t...: It is queued to fire on the next command with the view the shooter drew ([method take_late_fire]); one too old is counted as late and dropped.
- How many ticks after its own a late shot is still fired: the shot rewi...: A server running far below its tick rate (64 bots: 4-10 frames a second, 7-16 ticks a frame) hands commands a whole frame late, and a fixed 16 dropped those taps although the rewind could still stand the target where the shooter drew it.

## `game/fc_net_bridge_world.gd`

- How far, in ticks, a shot's view tick may sit before its bracket's old...: A client never draws before the older sample it names ([method GSNetInterpolator.bracket_at]), but one that stalled a frame measured its view lag on the frame before the command's tick moved on, so the view tick it sends lands up to one tick before the pair it drew: the body was drawn at the older sample, and the shot is traced there, not refused.

## `game/fc_player_body.gd`

- Builds the avatar's rig under [member body_mesh]. Returns whether anyt...: [b]A failure here falls back to the capsule rather than leaving nothing.[/b] A player who is invisible because their crest is from a newer build is worse than one drawn as a capsule — and `conform` already drops a part it does not have, so reaching this at all means the schema itself would not build.

## `game/fc_player_figure.gd`

- The pistol and revolver carry, raised. The shared one held the grip at...: From behind it read as a gun pointed at the floor between the knees, down and back past the thigh while running (FC judge, real_match revolver D2, D8). A low ready at the chest, the muzzle a little down, and an aim out at shoulder height, all within the arm's reach. The sprint grip is set higher than the ready: the sprint's lean carries the hands 0.35 m lower (1.14 here drew the muzzle at 0.70 m).
- The rocket launcher, shouldered (gs-player-char 112 names it its own c...: The grip under the shoulder, the tube level along the look, the same stance moving, reloading and deploying.
- At 1.30 m and 0.36 out the fore-end stood 0.11 m past the support hand...: Straight out at 0.30 the fore-end stood 0.86 m from the support shoulder, 0.17 m past the arm's reach: the support hand hung short of the gun in every aimed and fired frame (carry probe). In toward the chest and turned across.
- A long stock (the marksman and the sniper) runs back past the chest: t...: Turned 35 degrees across from 0.10 out, the butt ran past the shoulder over the upper arm from the front and the scope sat under the chin: in and lower, turned less, it seats in the shoulder pocket. At 1.31 the arm could not get the hand that high: it stood 0.33 m over the shoulder, the gun turned 14-18 degrees down from it, the stock 0.56 m over the shoulder (the judge's dark block) and the fore-end 0.27 m past the support hand while running (Rail Rifle judge D1, D2, D4; headless_figure_fit's rail checks). At the shoulder, nearly level. Walking and crouch-running that still stood 0.15-0.17 m over the shoulder: 0.03 lower (Rail Rifle judge round 9).
- Grip high and in, the stock up in the shoulder pocket, the fore-end wi...: Moved in toward the support shoulder, out from the vest and muzzle-down: with the grip at the right hip and the gun turned 26 degrees across, the torso hid the support hand from the 3/4 and behind-right views (FC carry judge).
- FC's own stances, for [member GSHumanoidCarryPose.class_styles]: a lon...: FC holds it at a high ready, grip at the chest and the muzzle 8 degrees down, and shoulders it to aim (SWAT judge, fc-swat-gait-arms-1). Set on the figure, not handed to one `set_class`: fc-weapons' world model names the class of the gun in hand too, and that drew the shared stance again.
- The velocity the figure strides and leans by: the drawn velocity, its...: The replicated velocity is what the mover asked for; a body pushing into a wall or a step it cannot take (the stair block on dm_atrium) keeps a run speed while it stands still, and was drawn running on the spot (moonwalk) and leaning into the wall (the SWAT's head and gun in the wall). The cut never raises the speed (a teleport or respawn stays at the drawn speed) and eases over [constant STRIDE_EASE_HZ], so a frame the drawn position holds (snapshot timing) does not drop a stride. Once per rendered frame: the fallback path asks again.

## `game/fc_player_held_gate.gd`

- `cl_fire_budget_us`: microseconds a frame spends drawing other bodies'...: Measured 2026-12-17 at 63 bots, 4 alternating pairs: p95 20.51 ms unlimited vs 20.80 ms at 3000, within noise, so it stays off until a run shows a gain.
- One kick however many uses the snapshot covered, the way `AwWeaponNet....: While the client presents its bodies ([method open_fire_batch]) a shot waits for [method flush_fired]: the flash is drawn from the gun hand, and before the figures are stepped that hand still holds the last pose drawn, a frozen or hidden body's from frames ago (the real match's flash at the shin, the swat's gun gone from the hands as it fired).

## `game/fc_player_sim.gd`

- Settles the weapon a client's firing command says it fired with ([memb...: Only a switch already under way that this server has run for at least its holster and deploy ([method _switch_owed]) less [member fire_settle_slack_ticks] is settled, so a claimed weapon cannot skip a switch: a weapon not carried, or a hand that is not switching to or from it, is left alone.

## `game/fc_player_tunables.gd`

- How far above the crouched hull the hit zones squeeze to, in map units...: The hull, the eye and movement keep the crouch height.

## `game/fc_process_spans.gd`

- Splits a recorded frame's process phase into spans the dot profiler's...: Every timed section (`arena.present`, `arena.audio`, ...) nests inside it, so its self time is the nodes nobody times: other `_process` scripts and the engine's internal process (AnimationMixer/AnimationTree, particles, ...). - `arena.pf_tail`: from the last node's `_process` to RenderingServer.frame_pre_draw: deferred calls (skeleton updates), transform notifications, timers, tweens and the engine work before the draw. This node runs first by process_priority and its child last; outside a trace each pays a call and a test a frame. `--pf_split N` (a bench's `-- --pf_split 3`) splits `arena.pf_nodes` further for one recording: a marker node goes before each node down to depth N from the root, and each marker opens a span `arena.pn.<parent kind>/<kind>` that the next marker closes. Kinds are script file or class names, so 31 players' nodes sum into one row. Diagnostic only: the markers stay until the scene changes. `--pf_split_max M` caps the markers (0, the default, is no cap). A cap that is hit is logged as an error: every node after the last marker is then billed to that marker's span, which reads as a fake cost there. With `--pf_split` on, `arena.pf_tail` gets two probes inside it: `arena.pf_tail_msgq` from the last node to a call deferred from it (the deferred calls queued during the process phase: skeleton and other dirty-flag updates), then `arena.pf_tail_timers` to a zero SceneTreeTimer's timeout (queue_free deletions and timers). The rest of pf_tail is tweens, transform notifications and the engine's servers before the draw. `--pf_msgq 1` (with `--pf_split`) splits `arena.pf_tail_msgq` by who queued each deferred call: every marker also queues a call when it runs, and the queue runs in the order it was filled, so the deferred calls the nodes after a marker queued (a Skeleton3D's pose update, a `call_deferred`, a `set_deferred`) run between its call and the next one's. Each lands in `arena.mq.<parent kind>/<kind>`, the marker's own name with `mq` for `pn`; `arena.mq.head` is the time before the first marker's call. Every marker's call costs about a microsecond, so read a row by its excess over the many empty ones.

## `game/fc_shot_recoil_trace.gd`

- Where a drawn body's bullets went off its view, rebuilt on this client...: The server turns every hitscan bullet by [method GSWeaponRecoilRules.apply]'s offset (the residue of earlier kicks), and a shooter holds a burst on target by pulling the view down by as much: a tracer drawn along the replicated view alone went that far under the bullet, a sustained burst's into the floor at the target's feet (the judge's floor tracers). The burst is rebuilt here with the server's rules and the weapon's tuning, the way fc_kill_pov_recoil.gd rebuilds a killer's kick; the clock is this client's, so a shot's tick is near, not equal to, the server's. Drawing only.

## `game/fc_sim_pacer.gd`

- The likely cause of a window that fell behind: a tick dearer than its...: [param gap_max] is the longest frame gap of the window and [param tick_max] its dearest tick: one hitch longer than [param step_cap] periods loses ticks the engine never catches up (the owner's respawn snaps, fc-owner-lag-1), and is too rare for the 5% shares above, so it is named on its own.
- Calls gs-sim's `GSSimTimer.apply_process_qos(mode)` when the library h...: Mode 0, or a library without it, keeps today's path (the resolution request alone): `--sim_process_qos`.

## `game/fc_sim_server.gd`

- `SOAK_SAMPLE`: what could grow with match time, once per report window...: `SOAK_NODES total=N | Class a, Class b, ...`: the `top` most numerous node classes (a script's file name where it has one) in the whole process tree, so a soak run on a client that hosts the sim names what grows, not only how much. Walks the tree: on only with `--soak_nodes N`.
- Whether the server paces its own frames (the sleep then spin of [FcSim...: (the owner's 2026-12-12 run held 56 of 66 at 2-8 ms ticks with the engine pacing).
- Where a window's ticks went at the frame level: frames a second, the l...: Low tick cost with no capped frame and time scale 1 says the ticks went missing outside the engine's catch-up (a pace follower, a stretched clock), not in a slow frame.
- The loud line for a window that held [param held] ticks a second of [p...: [param frames] (from [method frame_line]) follows it: a player's quiet game prints no other line, so this one carries the frame evidence.

## `game/fc_spawn_facing.gd`

- Turns a spawn that looks at a wall to look along the longest open line...: A converted map can hand every spawn one yaw (dm-hot-cn-v1: 49 of 50 points at -90) or none (the surf maps: all 0), so a point in a corner starts its player staring at brick (nightly fc-ffa-gungame-spawn-audit-1; `headless_spawn_audit` counts it per map). A point whose own yaw has a clear line is left exactly as authored; only one that ends inside [constant NEAR] metres is turned, to the nearest of [constant STEPS] headings whose line runs farthest.

## `game/fc_team_bodies.gd`

- The mip bias a team body's atlas takes against the viewport's: minus w...: [param biased] is false where the renderer ignores the viewport's bias (compatibility, every web client).
- FC's team avatars: in a team mode every player on a side is drawn as t...: A free-for-all has no sides, so there each player is dealt one of the registered bodies by id (alternating, the same on every machine) with no tint, unless the player's own look is a choice and not the stock one; the client config `ffa_bodies` = 0 turns that off. The bodies are other people's art prepared on the kit rig (gs-player-char docs/avatar-prep.md) and are not in this repository: they come from the fc-player-classes pack (a store entry in content.lock.json, fetched into `res://assets/team_bodies` by `./fetch-content.sh`/gs-bootstrap). Each is a `<id>.glb` (web builds take the `<id>.webp.glb` the pack ships for them) in one of [member FcConfig.team_body_dirs], registered the first time a look asks. A side whose body is missing, the client config `team_bodies` empty, or the server's `team_avatars` rule at 0 draw each player's own look ([method FcAvatars.look_of]), the library people. Static, like the name tags' rules: the client follows the server's rules and sides once a frame ([method follow]) and every look built after asks here, the own view's arms and the portraits included.

## `game/fc_tick_retier.gd`

- Re-evaluates a solo server's tick rate while it runs. [b]Why it exists...: [b]What re-tiers.[/b] With `sv_retier_ladder` (default 66,44,33,22) the measured p95 tick cost alone (see [method step]); with it empty the player count (bots and humans) moving into another tier of `solo_tick_tiers`, and ticks that cost more than their length for `sv_retier_over_sec` seconds (one tier down until the player count changes again). [b]How a rate is applied.[/b] The engine's rate, every player's ([method FcGame.set_tick_rate]), gs-net's config and clock (snapshot rate kept an exact divisor), the lag-comp rings (per-tick, so emptied), bullet mirrors and the bots' think period (same thinks a second). Match, effects, objectives, drops and horde count ticks and cached the old rate when they were built, so by default (`sv_retier_reload` 1) the current map is rebuilt through [method FcGame.change_map], which is the one path that builds them all at the new rate; a re-tier restarts the match. Every client is then sent HELLO, which they adopt hot. Everything is a cvar and 0 turns each off: `sv_retier` 0 never re-tiers, `sv_retier_min_sec` 0 has no wait, `sv_retier_over_sec` 0 never steps down for load.

## `game/fc_trace_mirror.gd`

- Whether everything [param world] could touch this tick is in the motor...: A mover (the motor's mirror does not follow movers yet), a toy or weapon drop (never mirrored), a physics hull, or a mirrored brush the body excludes sends the body back to the space, so those still collide exactly as before.
- gs-sim's collision mirror of the map in play (cvar `sv_trace_mirror`):...: Moving bodies (AnimatableBody3D, the `trace_dynamic` group) are re-posed once a tick. Off by default: rest and overlap match Godot Physics exactly (SAT port), but Godot's cast_motion carries a shape's shortened motion into the next object's test in BVH order, so the mirror's casts can report an earlier hit than the space does; the suite headless_motor_mirror counts those. Without the library, or at 0, every query asks the space. A map that ships a baked blob beside its manifest ([method bake_path], written by [code]to_bytes[/code]) loads its static part from it instead of walking the scene; moving bodies are still read from the scene. Typed loosely on purpose: a build without the class still parses this file.

## `game/fc_view_arms.gd`

- The per-frame fit of [param rig] to the weapon [param model] holds, fo...: The kill view set none of it, so the killer's arms drew at a third of the gun's depth with the rig's default hand size: giant hands over a weapon that seemed to float beyond them (owner footage f300). [param has_min_depth] and [param has_draw_depth] are asked once.
- One dress per body for the live view and the kill view alike: sleeves...: The first-person glove of [param body_id]: its [member team_gloves] colour, else its sleeve's hue (tan on a [method sleeve_for]) at [constant GLOVE_VALUE], so the hand stands off a dark gun and wood and still belongs to the sleeve it comes out of.
- fc-weapons 64: the frame also keeps the hands as deep as the arms keep...: The frame places grips and the arms floor wrists, and a real hand's wrist sits its setback nearer the eye than the grip it closes on: a grip held exactly at the floor had its wrist pushed out by a hand, and the curled fingers closed 3.8 cm in front of the revolver's handle (headless_viewarms handle loop, revolver round 7).
- Tells [param model] the drawn size of [param rig]'s arms ([method tune...: Both distances are life-size arm lengths (a hand's share of the view, a wrist's setback behind its fingers): kept at life size, an aimed sniper's frame stopped scaling at 0.26 m and its support grip sat past the shrunk arm's reach. [param aim] (0 at the hip, 1 down the sights) eases the nearest grip from [constant HANDS_MIN_DISTANCE] to [constant AIMED_HANDS_MIN_DISTANCE] ([member aimed_sidearm_min_distance] in [param pose] pistol).
- The glove's brightness (HSV value) and its share of the sleeve's satur...: B5a round 1: revolver D2 "no leather or knuckle detail").
- The two-handed sidearm support hand (pistol, machine pistol, revolver)...: Edit any key of a GSViewHandPoses hand.
- Nearest a hand's wrist comes to the eye along the view (metres, gs-pla...: A derringer reloaded against a wall (its push tips the breech to the eye) drew the loading glove 2.5 views wide at 0.1 and 1.56 at 0.16 (headless_viewarms_swap); a hip grip sits at HANDS_MIN_DISTANCE (0.36) or more, so only such a hand is moved.
- How many times larger the gun is drawn than the life-size arms that ho...: At 1.6 the art's grips (about 0.68 m out in life terms) were at the end of the shrunk arms' reach: straight, stretched arms from the screen's corners (real_match judge). At 1 the grips sit at a bent arm's reach, and the hands, which would then be too large, are drawn by [member hand_gun_ratio] instead.
- Degrees every other two-handed kind's support hand turns round the bar...: The shotgun's pump hand has its own pose ([member shotgun_support]).
- Curls laid over gs-player-char's shotgun firing hand (its stock wrist)...: These wrap round its far side, 6 mm clear (FC judge, shotgun D1; headless_viewarms' wrap and mesh-contact checks for the shotgun).
- The revolver's hands: the pistol's, with the firing hand's last three...: In the pistol's firing hand the middle and ring tips hung 2.4 to 2.8 cm off the grip in the air and the index ran straight forward under the guard (FC judge, revolver round 4 D1: "fingers not wrapped, no trigger finger"; headless_viewarms measures the tips against the drawn mesh).

## `game/fc_weapon_drop_wiring.gd`

- Seconds a use press that found nothing to take is tried again every ti...: The press now stays pending; the delay is 0.7 s by default, so this covers it with a margin for the link's round trip.

## `maps/fc_box_grid.gd`

- A uniform grid over the XZ plane that answers "which boxes could touch...: The grid hands back a short candidate list, and the caller runs its own exact test on those, so the answer is the one the linear loop gave. Indexes come back ascending and unique, the order the list holds them in, so a caller that takes the first match, or sums in order, sees what the linear loop saw. Stateless per query (no stamp array), so a threaded tick may share one grid.

## `maps/fc_map_control_points.gd`

- Maps whose capture-the-flag flags stand on a control point other than...: so its flags stand on the second points, 55-65 m from the spawns, and 25v25 bots take them from the first minute. Remove the entry when the map's `flag_spawns` say this.

## `maps/fc_map_mechanics.gd`

- Removes every untagged damaging hurt volume that a spawn stands in, an...: A team-tagged volume carries its filter and stays.

## `maps/fc_map_mode_audit.gd`

- Mode id -> why the map cannot play it, for every mode [param doc] list...: Its team teleports (`team` red or blue, aimed at a balloon) are enabled by logic_relay, math_counter and logic_case capture logic that neither the converter nor Fatal Contact runs, so honouring them would be a guess: the map stays refused. A teleport aimed at a spawn is not a way up: it is `not_run.spawn_staging` (wn71's respawn pads), never travel; - the objective sits inside a hurt volume that kills ([constant KILLING_DAMAGE]).
- Which of the modes a converted map lists it can really play, read off...: The catalogue stores the refusals in `def.meta.unplayable` (`FcMaps.supports_mode`), so the M menu, the vote and the director never offer them; `headless_map_modes` prints the map x mode matrix and trigger audit.

## `maps/fc_prop_shadows.gd`

- A converted world's small static props cast no sun shadow: gs-game GSG...: The trim measures world sizes, so it runs once the level is in the tree; gs-map's prop shadow fold (GSMapPropShadow) must come after it, or each cell's shadows-only proxy keeps every small prop's shadow. So while the rules are here the world is drawn without the fold ([method fold_in_world]) and [method after_attach] trims, then folds. Older shells (gs-game under 68) keep gs-map's fold and every prop's shadow.

## `maps/fc_spawn_modes.gd`

- Drops the spawns a map's world doc keeps out of the mode being played.: A spawn in [code]worlds/<id>/<id>.json[/code] may carry [code]modes[/code] (ffa, tdm, gungame, cp, ...), set with the in-game map editor and applied by gs-map-convert's regen. The rule for "is this spawn in that mode" is gs-spawn's [code]GSSpawnWorldDoc.in_mode[/code] (untagged = every mode, [code]disabled[/code] = none), used here rather than restated. FC still builds its spawns from the legacy manifest, so each one is matched to the world doc's spawn at the same spot (within [constant MATCH_METRES] across, [constant MATCH_RISE] up: a spawn settled out of the floor has moved up a little). A spawn the doc does not list is kept. [b]Never empties a map.[/b] When the tags would leave no spawn, every spawn stays and it warns: a match nobody can appear in is worse than one on the wrong spots.

## `tools/anim_review.gd`

- A locomotion clip: the keys held through the whole 2.4 s clip, from a...: The player is first turned to the clearest way out ([method _clear_yaw]): walking at the lab's spawn yaw it met a wall of the hidden map after about 4 m, and the rest of the clip was a gun pulled back off that wall. Put back afterwards.

## `tools/anim_review_moves.gd`

- The animation review's movement clips that need more than held keys (t...: The unarmed clips lower the weapon at once (GSWeaponArsenal.empty_hand), so the first-person arms are the bare fists (gs-player-char API 79: the guard, and the pump while sprinting) and the outside views show the figure's unarmed run. The wall-run clips: a lab wall is raised beside the clearest axis-aligned way out, the player sprints along it and jumps, and FC's auto wall run (fc_player_tunables.gd: touching a wall in the air at 5 m/s or more starts it) carries it along the wall for the rest of the run. The figure's wall-run pose (gs-player-char API 81: the lean into the wall, the wall-side hand to it) is what the outside views show.

## `tools/anim_smoothness.gd`

- The weapon half of the animation smoothness check (docs/anim-review.md...: Per clip it prints `ANIMSMOOTH {json}` lines (weapon, anim, view, pass, rows). Run through tools/anim_smoothness.sh. A capture's other numbers (hand error, intersections) stay anim_review's.

## `tools/anim_smoothness_avatars.gd`

- The avatar half of the animation smoothness check (docs/anim-review.md...: Run through tools/anim_smoothness.sh; each clip prints a `VISUALQA {json}` line (its rows in "checks").

## `tools/fc_view_model_checks.gd`

- The model facts that do not change over a clip, measured once per buil...: (a floating scope ring or magazine) extra_len   the longest visible mesh in the view model outside the holder, as a share of the gun's length, with extra_part naming it (a second minigun beside the held one)

## `tools/hitch_sections.gd`

- offline_cost with a per-frame hitch breakdown: every frame over `--hit...: `--fine` adds the r_*/b_*/rb_* sub-span laps (FcFrameProbe.fine) so a bodies or present hitch names its part.

## `tools/perf_bench.gd`

- `--ctl-native 0|1`: the ctl_native cvar (FcPlayer.body_cols and GSFpsC...: `--tick N`: the game and engine tick rate (default: the game's, 66); 128 for the 128 Hz cost.

## `tools/real_match.gd`

- The frames after a reload ends hold fire: the base drive's bursts fire...: One held frame was not enough either: rm17/rm18 filmed 1 | 11 in two 4 fps cells and the judge read the next shot's 0 | 11 as "never loads" (headless_rockets proves the game loads it), so the loaded gun is held for [constant RELOAD_HOLD_FRAMES] frames.
- The real-match capture (docs/real-match-review.md) on gs-game's GSGame...: Each weapon also prints one REALMATCH line: the HUD's weapon name against the drawn model's name (a mismatch fails the run). godot --path . --script tools/real_match.gd -- --maps m1,m2 --modes ffa,tdm --tiers default,low --weapons rifle,revolver --bots 4 [--local-packs DIR] [--poi x,y,z] --actions fire,reload,draw,ads,sprint,jump,melee,crouch films each weapon once per action, as clip `<weapon>@<action>`: the action's key pressed on every few frames and the first-person frame saved on the tick after the press (ACTION_EVERY), so the frame shows the shot, the reload start, the draw, the aim-in, the dash, the jump or the swing as a player sees it in the match. --weapons all is the whole catalogue. --fit holo,laser fits those attachments (each on its own mount) to the filmed weapon before it is held; a refused fit fails the run. --list prints the scene matrix plan (item = weapon, clip = action; gs-game docs/visual-qa.md) and quits unloaded.

## `tools/real_match_avatars.gd`

- A camera spot around [param centre] at [param radius]/[param height] t...: Tried at [param heading] first, then turned a little further each way, then shrunk; a spot nearer the bot than [constant MIN_STANDOFF] is never taken (pulled in to where the sweep stopped, the lens ended inside the subject's own body). With no such spot it keeps [param last] while that is still [constant MIN_STANDOFF] off, else rises above the bot.
- The real-match avatar capture (docs/real-match-review.md "Avatars"): t...: It reuses tools/real_match.gd's boot, map entry, views and saving, so only what differs lives here: f_NNN  first person, the window itself with its HUD, the player wearing that body (arms, rifle in hand) t_NNN  a camera orbiting a bot that wears the body, 2.4 m out, full body, a steady 150-degree sweep over the clip (in the map's own light) o_NNN  the opponent's view: the same bot from 3.6 m in front at eye height, the way another player meets it Each clip prints one AVATARMATCH line: the body the HUD side expects against the one drawn, its texturing (no flat-colour materials), its height and whether it stands upright; ok false fails the run. godot --path . --script tools/real_match_avatars.gd -- --maps m1,m2 --modes ffa,tdm --tiers default,low --bodies fc_swat,fc_military `--list` prints the scene matrix plan (one `real` row per body) and quits without booting anything.

## `tools/real_match_legacy.gd`

- The real-match capture (docs/real-match-review.md): the client exactly...: Frames land where gs_game_visual_qa_shot.sh expects them (<out>/<item>/_frames/<weapon>/{f,t,o}_NNN.jpg), item = <map>_<mode>_<tier>. Each weapon also prints one REALMATCH line: the HUD's weapon name against the drawn model's name (a mismatch fails the run). godot --path . --script tools/real_match.gd -- --maps m1,m2 --modes ffa,tdm --tiers default,low --weapons rifle,revolver --bots 4 [--local-packs DIR] [--poi x,y,z]

## `tools/render_carry.gd`

- Other players' guns as the carry draws them: the offline client with i...: Written to screenshots/carry/<bot>_{side,front,quarter}_NN.png (tools/render_carry.sh joins them into strips). xvfb-run -a godot --path . --resolution 1280x720 --script tools/render_carry.gd [-- --bots 3 --frames 24 --carry 0] `--list` prints the scene matrix plan instead (one tp_carry row per weapon) and quits; `--weapon all` is every catalogue weapon. `--dist 1.4` brings the follow cameras closer (default 2.4), `--crouch 1` holds each bot crouched, `--crest ring` puts that crest on it. `--sprint 1` holds each followed figure at a full sprint blend. `--lab 1` is the frozen no-fire lab: every bot stands still holding fire (scripted, empty commands), the others are hidden, the followed bot is turned to a fixed yaw, and the three cameras (side, front, 3/4) sit at a fixed distance (`--dist`, default 3.0 here) without easing, so there is no flash, brass, reload or point-blank camera in the frames. `--weapon smg[,pistol]` hands each followed bot one of those weapons (one bot per id, re-selected each frame if its brain switches), for an outside view of each gun. `--carry 0` turns AwWorldModel.person_carry off: the held gun's own kick and reload dip, for the comparison.

## `tools/render_viewmodel_real.gd`

- The real offline frame of the local first-person weapon in the game's...: Then each scoped family (--scoped=a,b, default SCOPED; --scoped= for none) is aimed in until the scope is up and frozen: screenshots/viewmodel_scoped_<id>.png and a `VMSCOPE <id> cover=...` line, FAIL when the gun and arms cover less than MIN_SCOPED_COVER of the lower centre under the scope (the gun must show on the scope; 8f9dff54 hid it). A pixel count against the same frame with the view model hidden, not a golden, so the renderer does not move it. --scope-body=1 forces cl_scope_body on (the default); --scope-body=0 hides the gun and makes the check fail.

## `tools/sim_host_rotation.gd`

- The solo game as a player runs it (the client beside its own sim host)...: [codeblock] godot --headless --path . res://tools/sim_host_rotation.tscn -- [--maps hill-classic,cp-orange-final] [--bots 4] [/codeblock] Content comes from the game's standalone origin and key (gs-game's content.json), as a delivered game's does. [code]--cold_fetch 1[/code] gives this run an empty pack cache of its own (removed at the end), so every change downloads its map as a first-time player's does; [code]--pack_cache <dir>[/code] names the cache instead and keeps it. Both are gs-cloud's [code]GS_CLOUD_CACHE_DIR[/code], set before either process starts its content client: the sim server inherits it. A cold run also hides the local map roots (`FcImportedMaps.LOCAL_ENV`), or a machine with the maps/imported link would build every map from the link and fetch nothing.

## `tools/soak_sampler.gd`

- `--soak-every S` in tools/perf_bench.gd: every S seconds of the record...: depth `--soak-depth`). tools/soak_curve.sh --client compares the first window with the last. A Timer drives it, so the scan never runs inside `_process`.

## `tools/spawn_topdown.gd`

- Top-down frames of a map's placed spawns, so a person (or a fresh judg...: One frame per floor level (spawns grouped by height): the camera sits above the highest spawn of the level and clips everything higher than a head above it, so a roof or an upper storey does not hide the rooms under it. A site inside a wall or under a floor shows half-buried or not at all. xvfb-run -a godot --path . --resolution 1400x1400 --script tools/spawn_topdown.gd -- --local-packs DIR [--maps a,b] [--out DIR] Prints one `SPAWNTOP` line per frame with the counts and the closest pair of sites. Run it on a GPU box through tools/spawn_topdown.sh.

## `tools/use_key_probe.gd`

- The use key in a real window: the real offline client with the mouse t...: [codeblock] godot --path . res://tools/use_key_probe.tscn [/codeblock]

## `tools/viewport_mem.gd`

- What a SubViewport really costs on the GPU, beside the size x 8 x MSAA...: Run with `godot --path <any project> --script tools/viewport_mem.gd -- 1920 1080`.
