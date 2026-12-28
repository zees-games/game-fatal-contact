# The simulation off the render thread

Solo play runs the whole authoritative game (players, bots, weapons, projectiles) inside `_physics_process`, on the thread that also draws. At 24 bots a tick costs 8 to 13 ms of a 15.15 ms budget, so a frame that draws slowly owes two or three ticks, takes longer still, and the game settles at a fraction of the display rate. Making the tick cheaper helps by percents; taking it off the render thread removes it from the frame.

## Stage 1: the solo game in its own process (on by default)

The game launched as itself (`game/fc.tscn` the current scene) on a desktop build hosts; `-- --sim_host 0` opts out, `-- --sim_host 1` forces it. A suite, a tool or a shell that instances the client in its own scene stays in-process unless it sets `FcSimHost.forced`. `FcSimHost` (`game/fc_sim_host.gd`) starts the same executable again as a second, headless process on a free loopback port (`--headless --log-file user://logs/sim_server.log -- --sim_server 1 --port N ...`); that process runs the main scene, which hands over to `scenes/fc_sim_server.tscn` at once. No scene path or `--path` goes on the child's command line: a release export refuses both ("compiled without support for path overrides"). The host waits for the child's ready file; if the child dies while booting, the fallback line carries its exit code and the last errors of its log. Then the host joins it with a `GSClientLink` over UDP. The client then takes the connected path it already has: it predicts its own player, interpolates everyone else from snapshots, and draws. The server process is the same `FcModule` on gs-server that a public server runs, so hit registration, lag compensation and every simulation result are the tested online ones; nothing in the simulation changed.

- It is a launch flag, not a console cvar: it is read before the client builds anything, like `--map`.
- `--offline` keeps it on: it means "no remote server", and the client hands the host's link to `GSGameClient` as `local_link` (gs-game API 55), which that flag does not drop. So gs-bootstrap's `--play`, `--play-export`, `-Play` and `-PlayExport` (all pass `--offline`) are hosted; `-- --sim_host 0` still opts out.
- Any failure (no server scene, no port, the process dies, no join in time) is logged on `arena.client` and the stock in-process solo game starts instead.
- `FcSimWatch` (`game/fc_sim_watch.gd`) starts the server with pipes and looks at it once a second. The server's stderr goes to `sim_server.stderr.log` beside `sim_server.log`; a server that ends by itself is logged on `arena.sim_host` with its exit code and last lines, and one still running 10 s after the link was lost is logged as hung and ended. A Windows access violation is exit 0xC0000005.
- A gs-sim call that panics answers null. Read its answer untyped first (the null test in `FcWalkRows.run`): a release build that puts the null in a typed packed array can die with no message. That is the likely reason a round after a match end never started on 2026-12-23.
- The server ends a few seconds after its one remote player left, and after two minutes if none ever came. A process cannot ask the OS about its parent, so it watches its sessions.
- The link sits at `/root/ArenaSimServer/Server` in the client because RPCs address nodes by path and that is where the server's node is.
- `tools/perf_bench.sh ... -- --sim-host 1` benches it; the server prints a `SIM_HOST` line with ticks per second and ms per tick. `headless_sim_host` covers the start, the join and the shutdown.

Measured numbers live on the nightly item `arena-perf-bench-1`, not here.

### What the owner of the process can do

The player who started the process also has full workbench (`;`) and map editor (F9) rights, with no admin account and no `sv_workbench_remote`. The proof is a secret made for this launch and handed to the child in its environment (`GSGameHostProof`, gs-game API 84); the port listens on 127.0.0.1 only, and another process that joins it without the secret is an ordinary player. With an older shell there is no secret and solo plays without edit rights. A dedicated server takes no such proof: its admin rules stand.

- An edit applies in the running match and is saved at once under `user://cfg/server`, so the next start has it.
- `workbench export` in the console (or Export in the panel) writes every saved edit to one zip and prints its path. `workbench import <zip>` on a dedicated server's console, or Import in an admin's panel there, applies and saves it. Player spawns and map weapons travel, and so do game settings and the flashlight; zones, props and flags are not edited here.
- `headless_solo_edit` covers all of it through a real child process.

The client owns its server process (`FcSimOwner`, `game/fc_sim_owner.gd`; the client half is `FcHostConsole`). A console line no local command claims goes up as `Ask.HOST` and the answer comes down as the HOST sub-kind of the MORE event (`fc_host_wire.gd`); every other server drops the ask. So `bot_quota` (counted with the player, as solo counts it), `bot_difficulty` (the menu's saved pick and `--bot_difficulty` too), `sv_cheats` and every other server name work at the solo console and as `+name value` launch lines. Three verbs are the owner's own: `host_names` (the names Tab and launch lines learn), `host_change <map|-> [mode]` (what M calls; a pack map is fetched by the client first, both read one `user://`) and `host_pause 0|1` (the game stops ticking; the link and snapshots carry on). The server process plays a map until it is changed: no map clock, so no vote or rotation.

Match end, the kill view, the team menu and chat take the connected paths, the ones a public server tests.

A pack the TMC shell delivers for solo hosts too, on a desktop shell. The shell registers its solo session as `gs_solo`; one with `sim_child_args()` counts as launched, and its args (`--solo`, `--solo-version`, `--solo-packs`, the cache folder and any `--content-url`) go on the child's command line. The child is the shell executable: it mounts exactly those packs, with no menu or sign-in, and loads the client scene, which hands over to the server scene inside the shell instead of changing the scene. `FcSimHost.server_scene()` and the module path are rebased onto the pack's mount (`FcPaths`), because the publisher does not rewrite paths inside a `.gd`.

Not covered: the web. A browser build cannot start a second process, so `wanted_for` is false there and solo stays in-process. Workshop-subscribed packs are not passed to the child.

## What must stay on the main thread

The scene tree and everything that hangs off it: adding, removing or reparenting nodes, node transforms, `AnimationTree`, `Skeleton3D`, particles, decals, `AudioStreamPlayer` and all effects, UI, input events, and `get_world_3d().direct_space_state` unless the project runs physics on its own thread. `RenderingServer` and `PhysicsServer3D` calls are queued and safe from a thread; `Resource` loading is safe through `ResourceLoader.load_threaded_request`. A script object touched by two threads needs its own lock: GDScript containers are not thread safe for a writer and a reader. Check `GSPlatform.has_threads()` first; the web build without threads must keep the stock path.

So a simulation thread may own plain data (states, commands, the rewind history, shape queries against a space it owns) and must hand the scene a finished snapshot.

## Physics space queries (a server with physics on its own thread)

A server owner may turn on `physics/3d/run_on_separate_thread` (or run Jolt) in an `override.cfg`; the default stays off. Then a query on a physics space (`direct_space_state`, a ray, a shape cast) is safe only inside the physics step. The rule is gs-physics' (`docs/threading.md`): **a request handler queues, and the next tick answers**. Packets are polled in the idle frame, so everything `FcNetBridge._on_request` does runs outside the step.

| Request | What it reaches | Where it runs |
| --- | --- | --- |
| PROP_TOOL | `FcProps.act`: `GSPhysGun.grab`, `GSGravGun.punt`/`pull` trace the space | queued (`FcProps.queue_act`), answered at the top of `FcProps.tick`; the origin is the muzzle at that tick |
| READY, RESPAWN | `mark_ready`, `GSKillViewServer.skip`: a spawn, whose sight test is `combat.trace` (the physics space on an imported map) | queued (`_tick_asks`), answered at the top of `server_tick` |
| FOV | a number on the player | at once (no query) |
| ATTACH | `FcAttach.serve`: the catalogue's `validate_fitting`, then `arsenal.fit` | at once (no query) |
| HOST | the sim host's console lines (`host_change` changes the map) | at once: only the solo sim host's own process answers it |

Every file under `game/` and `maps/` that queries a space is in `headless_match`'s audit table (`SPACE_QUERY_FILES`, part 10), marked `tick` or `client`; a new one fails the suite until it is placed. In the tick: the bots (`fc_bots_world.gd`, its sight in `fc_bots_world_sight.gd`; `fc_bots_world_nav.gd` on worker tasks joined inside the tick), `fc_drops.gd` (the floor under a kill's drop), `fc_glass_trace.gd` (a spawn's sight through glass), `fc_map_io.gd` (use presses), `fc_projectile_rows.gd` (the flights' sweep), `fc_props.gd`, `fc_surf.gd`, `fc_vehicles.gd` (a round against the vehicles, from `before_players` and `after_players`). Client only, never on a dedicated server: `fc_client.gd`, `fc_client_frame_presentation.gd`, `fc_concussion.gd` (whether a wall covers you from a blast), `fc_kill_pov_lens.gd`, `fc_player_build.gd`, `fc_player_state.gd` (the crowd's occlusion, once a frame), `fc_player_sim.gd` (`shot_fx_trace`, a zone ray for the drawn spark, no physics space), `fc_presentation_vars_and_frame.gd`, `fc_touch.gd`, `fc_vehicle_client.gd` (what blocks the chase camera), `maps/fc_bsp_map.gd` (`on_sky`). The clear check before a player is bound to the trace mirror is gs-sim's (`GSSimTraceNear.bind_all`, called from `fc_trace_mirror.gd` in the tick with `sv_trace_mirror` on), so the table has no row for it.

Console lines, chat commands, admin actions and the map sync's peer reports also arrive in the idle frame, and those that respawn somebody go through the tick gate (gs-physics GSTickGate, `FcGame.tick_gate`): armed only by `FcModule` at load, opened first thing in `FcNetBridge.server_tick` (the server tick, from the module's `_physics_process`), disarmed at unload. Unarmed (solo, a client, a suite on a bare game) and inside a physics frame it runs at once.

| Way in | What it reaches | Where it runs |
| --- | --- | --- |
| `fc_restart` | `game.start`: everybody respawns | `tick_gate.run`, at the top of the next tick; the reply goes at once |
| `fc_mode` | `game.change_map` with the new mode, only when idle and the map can host it (else pending for the next map) | a bad mode is refused by the cvar's validator before it is stored; the change, its log and a failed change's revert at the next tick |
| every map change: `map`, `fc_map`, a host's startup map (`FcServer.change_to`), the vote (map and mode choices), the rotation at a map's end, `host_change` | `FcMapSession.change_to_map` | `await tick_gate.reached()` before the swap, so it resumes inside the tick |
| an admin respawn (`GSModTools.ACTION_RESPAWN`, `!respawn`) | `game.respawn_player` | an absent player fails at once; the respawn at the next tick |
| the team menu bringing a player back (a side chosen from spectating, `play`) | `game.respawn_player` | the same |

`headless_match` (part 10, `TICK_GATED_FILES`) fails if one of those files stops naming `tick_gate`. `FcGame.respawn_player` itself is not deferred: the match's own respawns already run in the tick, and suites call it directly.

## Later stages

1. The same server in a thread of the client process, joined through an in-memory transport instead of a socket. It needs the simulation free of scene-tree calls (today `FcPlayer` bodies are nodes), which is the real work; it buys web-with-threads and delivered packs.
2. Double-buffered snapshots for presentation: the simulation writes buffer A while the frame reads buffer B, swapped at the tick boundary with one atomic index, so drawing never waits for a tick.
3. Fork-join inside a tick: `WorkerThreadPool.add_group_task` over players for the movement step, joined before weapons resolve, so results stay ordered and identical. Smaller win than moving the tick, and only once the bodies are thread-owned.

## Falling behind on Windows

The child is started at the client's priority, so a 16-bot render client's threads can win cores from the 66 Hz sim. `FcSimHost.raise_priority` lifts the child to AboveNormal on Windows (PowerShell, fire and forget). The child's frame cap (`max_fps` = tick rate, set by gs-server for a headless process) is not the cause: physics catches up from its accumulator, 16 steps a frame since v0.1.85. Not measured on Windows (no Windows box on gpu.sh); the owner's next run should show `SIM_HOST_TICK` p95 and the behind line.

### Pacing and the behind line's cause

On a coarse OS timer the child paces its own frames (`FcSimPacer`, `game/fc_sim_pacer.gd`): `-- --sim_pace auto`, the default, probes a few 1 ms sleeps at start and paces only when their median overshoots by over 2 ms; `1` always paces, `0` never (the engine's `max_fps`). The engine sleeps with the OS timer, which on Windows rounds to its 15.6 ms tick unless the resolution was raised, so a 15.15 ms frame could become 16 to 31 ms and the ticks arrived in bunches. The pacer (gs-sim's `GSSimPacer`; without it the engine paces) sleeps once with a high-resolution timer and spins the last stretch to the deadline; its margin follows a running average of the sleeps' overshoot (quick to rise, quick to forget one late wake), so a coarse timer that overshoots every sleep makes it spin the whole wait while a busy box's occasional late wake does not (spinning there takes a core from the client and gets the spinner preempted, which made ticks later on a loaded box). Forced on a good timer it costs about 8% of a core in the spin and a coarse one about 75%. With pacing on everywhere, `headless_hosted_view` failed 4 of 7 runs on the shared test boxes (view and eye jumps while the server's ticks were on time) against 0 of 5 with engine pacing, so a fine timer keeps the engine's pacing.

A frame that ran past its deadline starts the next one at once (`next_deadline` in gs-sim's `pacer.rs`). Until 2026-12-21 a frame late by a period then waited a whole period more, so one spike left every later frame running several ticks: at 13.3 ms a tick the server settled at about 8 frames a second and hit the step cap, though each tick fitted its 15.15 ms. Only Windows (and Linux on a coarse timer) uses the pacer, so no Linux bench showed it. `--sim_pace_catchup 0` keeps the old wait, for an A/B; `--sim_pace 1` paces on any system.

A coarse timer alone does not lower ticks per second: the physics accumulator catches up, and `tools/timer_repro/run.sh --coarse 1` (an `LD_PRELOAD` that rounds sleeps to 15.625 ms) held 66.0 of 66 on both pacings. It shows as jitter: late ticks (gap over 1.5 periods) 42 to 51 of 330 a window with the engine's pacing, 0 to 1 with the pacer, and with `--cores 0-1 --hog 3` (three busy threads on two cores) 46 against 25. `SIM_HOST_PACE` prints each window's tick gap p50/p95/max, late ticks, the worst sleep overshoot, the spin loop's stalls (the thread descheduled), the spin share and frames that took over a period. The `SIM_HOST BEHIND` line ends in `likely cause:` from them: ticks too dear, frames too dear, starved (a stall of a quarter period or more), or timer (an overshoot of the same). A log that says "timer" or "starved" is not the simulation's cost.

The catch-up is not yet measured on Windows. `GSSimPacer` holds the 1 ms resolution (`--sim_native_timer`, on by default; `0` leaves the pacing to the engine). At boot the child calls `GSSimTimer.apply_process_qos(mode)` where the library has it (`--sim_process_qos`, 1 by default; 0 keeps the path before it). On Windows, mode 1 turns power throttling (EcoQoS) off for the process, holds the 1 ms timer and raises the priority class to at least normal; 2 raises it to at least above normal. Elsewhere it sets nothing. Its line ends the pace path on the `SIM_HOST_PACE` line and in the frames of every BEHIND line (`; boot: process qos 1: ...`). Pass either flag on the game's own command line and the host hands it to the child.

Behind a slow server the client's clock follows the server's pace rather than flickering ahead of it. gs-net's `pace_hold` does this, and FC sets it through `--cl_pace_hold` (on by default, `0` off). `headless_hitreg_slow` checks hit-reg against a server held to 56 fps.
