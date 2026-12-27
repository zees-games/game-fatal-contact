![Fatal Contact banner](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/banner.png)

A fast first-person shooter for [Godot 4](https://godotengine.org/), built on the [**GameSpice**](https://gamespice.net) platform and addon collection. It is also the reference game for GameSpice: new games are started from a copy of it.

![Preview](https://github.com/zees-games/game-fatal-contact/blob/main/images/preview.gif?raw=true)

**[Watch the full gameplay video on YouTube](https://www.youtube.com/watch?v=amsrxspuzhE)**, showing the game as of December 25, 2026.

*Play on the test server [here](https://moddingcommunity.com/arena/s/arena01/play).*

The project and its assets are open source under the MIT license. Only the back-end web infrastructure is not; if you use your own authentication back end instead of GameSpice, you build that part yourself.

Fatal Contact is one of Zee's Games, a collection of open source multiplayer games built on the GameSpice platform and run on live servers. It was written with Claude Code and is MIT licensed. If something breaks or feels wrong, please file it on the [issue tracker](https://github.com/zees-games/game-fatal-contact/issues).

## Screenshots

| | | |
|---|---|---|
| ![Start menu](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/start_menu.jpg) | ![Play Solo: map picker and match options](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/play_solo.jpg) | ![Server browser](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/server_browser.jpg) |
| Start menu | Play Solo: map picker and match options | Server browser |
| ![Loadout menu with point costs](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/loadout_menu.jpg) | ![Gunsmith: attachments on the marksman rifle](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/attachments_menu.jpg) | ![Marksman rifle from the hip](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/hip_view.jpg) |
| Loadout menu with point costs | Gunsmith: attachments on the marksman rifle | Marksman rifle from the hip |
| ![Aiming down the marksman rifle scope](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/ads_scope.jpg) | ![Team deathmatch firefight: headshot, killfeed, killstreak](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/firefight.jpg) | ![Map overview of dm_pit](https://raw.githubusercontent.com/zees-games/game-fatal-contact/main/docs/screenshots/map_overview.jpg) |
| Aiming down the marksman rifle scope | Team deathmatch firefight: headshot, killfeed, killstreak | Map overview of dm_pit |

## Download / Getting started

Download the bundle from the [Releases page](https://github.com/zees-games/game-fatal-contact/releases). It needs nothing but Godot: every addon is already inside, copied at a pinned commit. Bundles are attached from the next release on; until the Releases page lists a `-bundle.zip`, use the developer path below.

1. Install [Godot 4.7](https://godotengine.org/download).
2. Download `game-fatal-contact-<version>-bundle.zip` and unzip it.
3. In Godot, choose Import, pick `project.godot` in the unzipped folder, and press play. The first open imports every asset, which takes a few minutes.

| File in the bundle | What it is |
| --- | --- |
| `README-FIRST.txt` | These steps |
| `REQUIRED_ADDONS.md` | Every addon the game needs: repository, ref, exact commit and licence |
| `SHA256SUMS` (beside the zip) | Checksums of every release file |

The bundle holds the game and its three built-in maps. The large map, model and sound packs stay on the content server and are not in the download.

A plain `git clone` of this repository does not run on its own: the addons are separate repositories and are not in it. Started that way, the game names the missing addons and links here.

### For developers: GameSpice bootstrap

You need [Godot 4.7](https://godotengine.org/download). The game is built from GameSpice addons, each in its own repository. The easiest way to get everything is [gs-bootstrap](https://github.com/gamespice-platform/bootstrap), which clones every project and links the addons in:

```bash
git clone https://github.com/gamespice-platform/bootstrap.git gs-bootstrap
cd gs-bootstrap
./bootstrap.sh
cd projects/game-fatal-contact
./game.sh
```

On Windows, run `bootstrap.ps1` and open the project in Godot.

| Command | What it does |
| --- | --- |
| `./game.sh` | Play offline against bots, in a window |
| `./game.sh online` | Start a local server and the browser client, and print the link |
| `./game.sh online down` | Stop them |
| `./game.sh server` | Start a local dedicated server only |
| `./game.sh test` | Check every script and run every test suite |
| `./game.sh shot` | Save a screenshot to `screenshots/` |
| `./game.sh help` | All options |

Without the map packs the game plays its three own maps. With bootstrap, fc-surf-dm-maps is linked at `maps/imported` and fc-dm-maps at `maps/imported_dm`. To play one map offline: `./game.sh -- --offline --map surf_10x_reloaded_fixed` or `--map gg-woods`.

`online` and `server` use [gs-server-deploy](https://github.com/gamespice-platform/server-deploy), which bootstrap clones next to this project. Run its `./setup.sh` once first.

## What works today

| Feature | State |
| --- | --- |
| Fast first-person deathmatch on the three built-in maps | works |
| Offline play against bots (`./game.sh`) | works |
| Local online play and dedicated server (`./game.sh online`, `./game.sh server`) | works |
| Surf and deathmatch map packs through bootstrap | partial |
| Headless test suite (`./game.sh test`) | works |

## How it plays

You fight on three built-in dev-textured maps (`dm_atrium`, `dm_pit`, `dm_box`), plus optional map packs:

- **Combat surf maps** from [fc-surf-dm-maps](https://github.com/zees-games/fc-surf-dm-maps), imported through [game-airdrift](https://github.com/zees-games/game-airdrift)'s map format.
- **Deathmatch and gun game maps** from [fc-dm-maps](https://github.com/zees-games/fc-dm-maps).

The game does not ship these maps. A server names them in its content configuration and each one is fetched as its own pack. On a surf map you get surf air control, so you can ride the ramps; on the built-in maps the normal air control applies.

### Modes

The goals below are defaults. Set `fc_scorelimit` and `fc_timelimit` to change them (0 means the mode's own value).

| Mode | What you do | Default goal |
| --- | --- | --- |
| Free-For-All | Everybody for themselves | 25 kills |
| Team Deathmatch | Red against Blue | 75 kills for a side |
| Siege | Everybody for themselves, against a horde of monsters, with props to throw | mode default |
| King of the Hill | Hold the one point in the middle | 90 seconds of holding |
| Capture the Flag | Take their flag to yours | 3 captures |
| Gun Game | Every kill gives you a different gun | first through the list |

Every round opens with one warmup: 5 seconds with everybody placed at their spawn and frozen (no moving, no shooting), then it goes live. There is no separate free-play warmup before it; a room waiting for its minimum number of players is the only time anybody moves before a round.

### Weapons and feedback

The weapons come from [fc-weapons](https://github.com/zees-games/fc-weapons): melee, sidearms, rifles, heavies and grenades, each with a view model, world model, sounds and recoil. A loadout is a melee weapon, a sidearm, a primary, a grenade and armour. All are free by default; a server can price weapons (`params.loadout_cost` in the weapon profile) and set a total with `mp_loadout_budget`. "Every spawn" next to Random rolls a new loadout at each spawn (`mp_loadout_random_on_spawn`).

The server confirms every hit and kill. You see a hit marker, damage numbers, medals (First Blood, Headshot, Double, Triple and Multi Kill, Revenge, Shutdown, Point Blank, No Scope, Long Shot, Nemesis), a killstreak meter and the points for each kill. A headshot kill gives its killer +5 health, up to 110. A critical kill drops points. Kill streaks and per-kill rewards (haste, empowered, health, armour) are available to server owners and off by default.

**Stomp.** Landing on another player's head kills them and bounces you up. The server decides it, so it works under prediction. Cvars: `sv_stomp`, `sv_stomp_damage` (0 is a kill), `sv_stomp_min_speed`, `sv_stomp_head_tolerance`, `sv_stomp_same_team` (off by default), `sv_stomp_bounce`, `sv_stomp_cooldown`.

### Player avatars

Every player is a SWAT or Military operator (the [fc-player-classes](https://github.com/zees-games/fc-player-classes) pack, fetched on its own). In a team mode a side wears one operator in its colour; in a free-for-all players are dealt one or the other by id, in their own colours. You can take them out:

| Switch | Where | Effect |
| --- | --- | --- |
| `fc_team_avatars 0` | server rule | Nobody on that server wears the operators |
| `team_bodies` (client config, `fc_team_bodies`) empty, or one entry empty | client `config_players/game.yml` | No operators (that side keeps the library people) |
| `ffa_bodies 0` (client config) | client `config_players/game.yml` | Free-for-all keeps the library people; teams still wear the operators |

A player whose own avatar is a choice, not the stock look, keeps it in a free-for-all. A client without the pack (offline, old build) shows the library people.

## Controls

Every key except Esc can be rebound under Menu, Controls. Changes apply at once and are saved.

| Key | Action |
| --- | --- |
| **WASD** | Move |
| **Space** | Jump (hold to keep hopping) |
| **Ctrl** | Crouch |
| **Alt** | Walk |
| **C** | Slide (Ctrl at a run does too) |
| **Shift** | Dash |
| **E** | Launch yourself forward |
| **Mouse 1** | Fire (hold to cook a grenade, release to throw) |
| **Mouse 2** | Aim down the sights |
| **F** | Flashlight (everyone sees your beam) |
| **X** | Bash with whatever is in your hand |
| **R** | Reload |
| **N** | Fire mode: semi, burst, auto (on guns that have more than one) |
| **1**-**5** / wheel | Weapon slot: melee, sidearm, primary, heavy, grenade |
| **Q** | Last weapon |
| **G** | Drop the weapon in hand |
| **Mouse 3** | Throw a grenade (hold to cook it) |
| **O** | Scope zoom level (the wheel does it too) |
| **V** | Push to talk |
| **Y** / **U** | Chat / team chat |
| **Tab** (hold) | Scoreboard |
| **H** | Help: modes and your key bindings |
| **Esc** | Menu and release the mouse; Leave is at the bottom |

In Siege, **E** picks up and drops a prop, **X** freezes it, **Z** punts it, and launch moves to **P**.

## Running a server

Settings are cvars. Set them in the server config, on the command line, or live from the console. `cvarlist arena_` lists every one with its description. (The `arena_` prefix is only the cvar naming.)

| Cvar | Default | What it does |
| --- | --- | --- |
| `fc_mode` | `tdm` | `free_for_all`, `team_deathmatch`, `siege`, `king_of_the_hill`, `capture_the_flag`, `gun_game` (the old `snipers` id now means `free_for_all`; snipers only is `mp_loadout_allow "primary=tag:scoped"`) |
| `fc_scorelimit` | mode's own | Kills to win (a side's, in team modes); 0 is the mode's own; gun game ends at its last gun |
| `fc_timelimit` | mode's own | Seconds a match lasts; 0 is the mode's own |
| `fc_warmup` | mode's own (0) | Seconds of free-play warmup before the first round; 0 is none, -1 is the mode's own. The frozen warmup every round gets is `mp_freezetime` |
| `mp_freezetime` | mode's own (5) | Seconds everybody is frozen at their spawn before every round; 0 is none, -1 is the mode's own |
| `fc_minplayers` | 1 | Players needed before a round starts |
| `fc_spawn_mode` | `scatter` | `scatter`, `avoid`, `weighted`, `furthest` or `random` |
| `fc_spawn_sites_per_player`, `fc_spawn_plan_players`, `fc_spawn_site_clearance`, `fc_spawn_site_open` | 5, 16, 1, 4 | generated spawn sites a free-for-all or GunGame map is topped up to (per player x planned players; 0 = off); see docs/modes.md |
| `fc_spawn_enemy_radius`, `fc_spawn_seen_factor`, `fc_spawn_min_gap`, `fc_spawn_rest_sec`, `fc_spawn_draws`, `fc_spawn_protection_relief` | 15, 0.05, 2, 8, 0, 0 | scatter (free-for-all, GunGame) tunables, 0 = off; see docs/modes.md |
| `fc_team_spawn_split` | 1 | Team mode on a map with no team spawns: cut the spawns into two halves, one per team (0 is one shared pool) |
| `fc_streak_rewards` | empty | Kill streak rewards as `streak:reward` pairs (heal, armour, haste, empowered), e.g. `3:heal,5:haste,7:empowered` |
| `fc_headshot_heal` | 5 | Health a headshot kill gives its killer; 0 for none |
| `fc_max_health_cap` | 110 | Most health a headshot reward lifts a player to (start health stays `fc_player_health`, 100); 0 is unlimited |
| `fc_kill_reward_heal`, `fc_kill_reward_armour` | 0 | Health or armour every kill gives |
| `fc_kill_reward_haste`, `fc_kill_reward_empowered` | 0 | Every kill gives haste (speed) or empowered (damage) for a while |
| `fc_loadout_roll_text` | 0 | Print "Random loadout: ..." when a loadout rolls at spawn |
| `cl_respawn_jump_gate` | 1 | Client: a Space that skipped the kill view does not jump on respawn until released |
| `fc_imported_rotation` | `all` | Combat surf maps in the rotation: `all`, `none`, or ids |
| `fc_surf` | 1 | Surf air control on surf maps (0 uses the normal one) |
| `fc_surf_airaccelerate` | 150 | Air acceleration on a surf map |
| `mp_teammate_passthrough` | 1 | Team modes: 0 team-mates are hit and block, 1 shots pass one at the muzzle, 2 every team-mate in the line |

Wall movement: `fc_wall_run` (1 on, 0 off); `fc_wall_jump` and `fc_wall_slide` work the same way. Fine tuning is in the `fc_wall_run_*` and `fc_wall_jump_*` cvars (minimum speed, duration, gravity, angle, push, body roll). `cvarlist fc_wall` lists them with their defaults and ranges.

`mp_teammate_passthrough` is shared with gs-combat, takes effect from the next shot and also covers rockets and grenades in flight. At 2 a team-mate never stops a shot, but a blast still reaches them.

### Ragdolls

Dead bodies fall as ragdolls from [gs-player-char](https://github.com/gamespice-platform/player-char). The server picks how each one falls and every player sees the same fall.

| Cvar | Default | What it does |
| --- | --- | --- |
| `sv_ragdoll` | 1 | 1 a physical body, 0 a quick fall with no physics |
| `sv_ragdoll_style` | `ragdoll` | `ragdoll`, `stiff` (one piece), `topple` (no physics), `hide` (vanishes) |
| `sv_ragdoll_time` | 10 | Seconds a body lies there before it fades |
| `sv_ragdoll_max` | 8 | Most bodies at once (default 8, 0 = unlimited); the oldest fades to make room |
| `sv_ragdoll_force` | 1 | How hard kills throw bodies; 0 drops them where they stood |
| `sv_ragdoll_reactions` | empty | Weights such as `headshot_launch=6,face_plant=1.5`; 0 turns one off |

### Bots

Bots come from [gs-bot](https://github.com/gamespice-platform/bot) and play the same solo and on a server.

| Cvar | Default | What it does |
| --- | --- | --- |
| `fc_default_mode` | `tdm` | The mode a solo game and a server start in |
| `fc_default_map` | `dm_atrium` | The built-in map they start on |
| `fc_solo_bots` | 5 | Bots a solo game starts with |
| `bot_quota` | 6 | Players to fill the server to; people take a bot's place |
| `bot_quota_mode` | `fill` | `fill`, `fixed`, `per_player` or `off` |
| `bot_difficulty` | `medium` | `easy`, `medium`, `hard` or `nightmare` |
| `bot_reaction` | 0.3 | Any single preset value, e.g. seconds before a bot fires on somebody new |
| `bot_personas` | empty | Deal each bot a character by weight (`warden:2,raider:1`); `off` uses one shared preset |

Each bot gets a character from `cfg/game/game-fatal-contact/bot/*.yml` (warden, raider, escort, marksman, runner, balanced). A character leans a bot toward defending, attacking or supporting in CTF, scales the server's `bot_*` values, and gives each bot its own aim spread.

`bot_difficulty` sets about thirty `bot_*` values at once. Change one after choosing a preset and it stays changed; `bot_settings` lists them and `bot_settings_reset` goes back to the preset. gs-bot's README has the full table. Solo, the same names work in the console (the key under Escape), and `./game.sh -- --bot_difficulty hard --bots 5` sets both at launch.

### Console commands

| Command | What it does |
| --- | --- |
| `fc_status`, `fc_score` | Match state and scoreboard |
| `map <id>`, `fc_maps`, `fc_nextmap` | Change the map, list maps, see what is next |
| `fc_modes` | List the modes |
| `fc_vote` | Open a map vote now |
| `fc_restart` | Restart the match |
| `fc_horde [clear]` | Show or clear the monsters |

### Admin commands

These come from [gs-moderation](https://github.com/gamespice-platform/moderation). Type them in the console, or in chat with a `!` in front.

| Command | Needs | Notes |
| --- | --- | --- |
| `noclip`, `god`, `buddha` `[player] [on\|off]` | `cheats` | With no player, they act on you |
| `hp <player> <n>`, `speed <player> <x>`, `gravity <player> <x>` | `cheats` | Speed and gravity go from 0.25x to 3x |
| `give <player> <weapon>`, `strip <player>` | `cheats` | |
| `freeze <player> [seconds]`, `unfreeze`, `slay`, `slap <player> [damage]`, `respawn`, `rename`, `burn` | `slay` | |
| `blind <player> [on\|off\|seconds]` | `slay` | Blacks out that player's screen |
| `beacon <player> [on\|off]` | `slay` | A ring and a ping on that player |
| `bring`, `goto`, `send <player> <to>`, `return` | `teleport` | |
| `modtools [player]` | `generic` | What is on a player, or what this game supports |

A player can be a name, `@me`, `@all`, `@others`, `@alive`, `@dead` or `@team:<n>`.

### The map vote

The next-map vote is [gs-vote](https://github.com/gamespice-platform/vote). The defaults (shown below) are in `game/fc_vote.gd`. To change them, create `user://cfg/arena_vote.json`, or use `GS_VOTE_*` environment variables or `--vote-*` arguments:

```json
{ "end_vote": true, "vote_lead_sec": 120, "include_extend": true, "extend_seconds": 600, "max_extends": 3 }
```

`end_vote: false` turns the end-of-map vote off and `include_extend: false` removes "extend" from the ballot. gs-vote's README lists every setting.

## Testing

```bash
./game.sh test                    # every script parses, then every suite runs
./game.sh test headless_match     # one suite
```

| Suite | What it covers |
| --- | --- |
| `headless_match` | A whole match with four bots, then the HUD, menus and weapons |
| `headless_bots` | A bot at each difficulty against a reference player |
| `headless_net` | A server and a client over a connection that drops packets |
| `headless_presentation` | What a client draws and plays |
| `headless_stack` | The whole addon stack together |
| `headless_admin` | The admin commands on a real server |
| `headless_imported` | A deathmatch on a combat surf map (skipped without fc-surf-dm-maps) |
| `dedicated` | A real server: boots, loads the game, runs its commands, unloads it |

## Code layout

| Path | What it does |
| --- | --- |
| `maps/fc_map.gd` | Builds each built-in map from a list of boxes: meshes, collision, and what a headless server checks shots against |
| `maps/fc_bsp_map.gd`, `maps/fc_imported_maps.gd` | Find the combat surf maps and build them |
| `game/fc_player.gd` | Movement, weapons, health and hitboxes on one body |
| `game/fc_game.gd` | Joins the addons together, e.g. turns a kill into a point |
| `game/fc_module.gd` | The dedicated-server side: cvars and console commands |

[`CLAUDE.md`](CLAUDE.md) has the reasoning behind each of these.

## Built on

The addons in `addons/` come from the GameSpice platform: [gs-achievements](https://github.com/gamespice-platform/achievements), [gs-animation](https://github.com/gamespice-platform/animation), [gs-audio](https://github.com/gamespice-platform/audio), [gs-auth](https://github.com/gamespice-platform/auth), [gs-bot](https://github.com/gamespice-platform/bot), [gs-bot-record](https://github.com/gamespice-platform/bot-record), [gs-browser](https://github.com/gamespice-platform/browser), [gs-camera](https://github.com/gamespice-platform/camera), [gs-chat](https://github.com/gamespice-platform/chat), [gs-cloud](https://github.com/gamespice-platform/cloud), [gs-combat](https://github.com/gamespice-platform/combat), [gs-console](https://github.com/gamespice-platform/console), [gs-core](https://github.com/gamespice-platform/core), [gs-effects](https://github.com/gamespice-platform/effects), [gs-entity](https://github.com/gamespice-platform/entity), [gs-flashlight](https://github.com/gamespice-platform/flashlight), [gs-fx](https://github.com/gamespice-platform/fx), [gs-game](https://github.com/gamespice-platform/game), [gs-input](https://github.com/gamespice-platform/input), [gs-leaderboard](https://github.com/gamespice-platform/leaderboard), [gs-lighting](https://github.com/gamespice-platform/lighting), [gs-loadout](https://github.com/gamespice-platform/loadout), [gs-map](https://github.com/gamespice-platform/map), [gs-match](https://github.com/gamespice-platform/match), [gs-menu](https://github.com/gamespice-platform/menu), [gs-mobile](https://github.com/gamespice-platform/mobile), [gs-moderation](https://github.com/gamespice-platform/moderation), [gs-net](https://github.com/gamespice-platform/net), [gs-npc](https://github.com/gamespice-platform/npc), [gs-npc-ai](https://github.com/gamespice-platform/npc-ai), [gs-npc-ai-director](https://github.com/gamespice-platform/npc-ai-director), [gs-objective](https://github.com/gamespice-platform/objective), [gs-peer-to-peer](https://github.com/gamespice-platform/peer-to-peer), [gs-physics](https://github.com/gamespice-platform/physics), [gs-platform](https://github.com/gamespice-platform/platform), [gs-player](https://github.com/gamespice-platform/player), [gs-player-char](https://github.com/gamespice-platform/player-char), [gs-player-class](https://github.com/gamespice-platform/player-class), [gs-player-controller](https://github.com/gamespice-platform/player-controller), [gs-profile](https://github.com/gamespice-platform/profile), [gs-profiler](https://github.com/gamespice-platform/profiler), [gs-props](https://github.com/gamespice-platform/props), [gs-replay](https://github.com/gamespice-platform/replay), [gs-save](https://github.com/gamespice-platform/save), [gs-server](https://github.com/gamespice-platform/server), [gs-server-query](https://github.com/gamespice-platform/server-query), [gs-settings](https://github.com/gamespice-platform/settings), [gs-sim](https://github.com/gamespice-platform/sim), [gs-spawn](https://github.com/gamespice-platform/spawn), [gs-spectate](https://github.com/gamespice-platform/spectate), [gs-sql](https://github.com/gamespice-platform/sql), [gs-stats](https://github.com/gamespice-platform/stats), [gs-team](https://github.com/gamespice-platform/team), [gs-ui](https://github.com/gamespice-platform/ui), [gs-user](https://github.com/gamespice-platform/user), [gs-user-avatar](https://github.com/gamespice-platform/user-avatar), [gs-voice](https://github.com/gamespice-platform/voice), [gs-vote](https://github.com/gamespice-platform/vote), [gs-weather](https://github.com/gamespice-platform/weather),
[gs-weapon](https://github.com/gamespice-platform/weapon), [gs-workbench](https://github.com/gamespice-platform/workbench),
[natural-disasters](https://github.com/zees-games/natural-disasters).

Game-specific content packs: [fc-weapons](https://github.com/zees-games/fc-weapons). The SQLite records backend uses the [godot-sqlite](https://github.com/2shady4u/godot-sqlite) extension.

## More from Zee's Games

These games all run on the same GameSpice addons, so they are the best place to see what the platform can do.

| Game | What it is | Source |
| --- | --- | --- |
| [Airdrift](https://zeesgames.com/airdrift) | Bunny hop and surf timer runs with Source-style movement and leaderboards. | [game-airdrift](https://github.com/zees-games/game-airdrift) |
| [Playlot](https://zeesgames.com/playlot) | A physics sandbox: spawn props, NPCs and weapons and build whatever you like. | [game-playlot](https://github.com/zees-games/game-playlot) |
| [Hungario](https://zeesgames.com/hungario) | Steer a hungry monster, eat to grow and outlast everyone else. | [game-hungario](https://github.com/zees-games/game-hungario) |
| [Buses From Hell](https://zeesgames.com/buses-from-hell) | Survive one or more crazy bus drivers trying to run you over. | [mg-buses-from-hell](https://github.com/zees-games/mg-buses-from-hell) |
| [Smash Copter](https://zeesgames.com/smash-copter) | Stay on wobbly platforms while a cannon rains props down on you. | [mg-smash-copter](https://github.com/zees-games/mg-smash-copter) |
| [Zombie Zone](https://zeesgames.com/zombie-zone) | Co-op zombie survival: escape through the city or survive waves. | [game-zombie-zone](https://github.com/zees-games/game-zombie-zone) |
| [Hide n Seek](https://zeesgames.com/hide-n-seek) | Hide as yourself; every hider caught joins the hunt. | [game-hide-n-seek](https://github.com/zees-games/game-hide-n-seek) |
| [Prop Hunt](https://zeesgames.com/prop-hunt) | Disguise as furniture and keep still while blindfolded hunters search. | [game-prop-hunt](https://github.com/zees-games/game-prop-hunt) |
| [Murder Mystery](https://zeesgames.com/murder-mystery) | Everybody looks the same. One of them has a knife. | [game-murder-mystery](https://github.com/zees-games/game-murder-mystery) |
| [Deathrun](https://zeesgames.com/deathrun) | Run a trap-filled course while the activators press every button they have. | [game-deathrun](https://github.com/zees-games/game-deathrun) |
| [Wipeout](https://zeesgames.com/wipeout) | Obstacle courses over water: sweeper arms, big balls and a fight at the finish. | [mg-wipeout](https://github.com/zees-games/mg-wipeout) |
| [Dangerous Delivery](https://zeesgames.com/dangerous-delivery) | Haul loads up mountain roads with no guard rails. Riskier runs pay more. | [mg-dangerous-delivery](https://github.com/zees-games/mg-dangerous-delivery) |
| [Look At Me](https://zeesgames.com/look-at-me) | Two dark houses, fifty levels, and witches walking every room. | [mg-look-at-me](https://github.com/zees-games/mg-look-at-me) |

Every game, its maps and its servers: [zeesgames.com](https://zeesgames.com).

## Status

- This game is still a big work in progress and in development. A lot of it works, but it is not ready for general release or use yet.
- [GameSpice](https://gamespice.net) and the games together are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time.
- It is developed by one person right now, [gamemann](https://github.com/gamemann).
- Expect rough edges, crashes and breaking changes.
- Report problems on the [issue tracker](https://github.com/zees-games/game-fatal-contact/issues).

## Credits

| Asset | Author / source | License | Where |
| --- | --- | --- | --- |
| Godot Engine logo (boot splash) | Andrea Calabró, [godotengine.org](https://godotengine.org/press/) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | `branding/splash.png` |
| Players and bots | Quaternius, [Zombie Apocalypse Kit](https://quaternius.com/packs/zombieapocalypsekit.html) | CC0 1.0 | [gs-player-char](https://github.com/gamespice-platform/player-char) |
| Avatar parts and horde monsters | Kenney, character kit skins | CC0 | generated from gs-player-char |
| Team body "fc_swat" (team avatars, not in this repository) | SpatialNeglect, after bobeer, VassKacsoHunor, Simon Coenen, Bzovius, Albin, Shedmon and h1ggs | CC BY 4.0 | the [fc-player-classes](https://moddingcommunity.com/a/152-fc-player-classes) pack (fetched, `fc_swat.glb`), [docs/client.md](docs/client.md#avatars) |
| Team body "fc_military" (team avatars, not in this repository) | jayb3e, "Game Ready Military Character" | CC BY 4.0 | the fc-player-classes pack (fetched, `fc_military.glb`) |
| Built-in map grid | Kenney, [Prototype Textures](https://kenney.nl/assets/prototype-textures) | CC0 | `assets/prototype/` |
| Medal icons | Kenney, [Board Game Icons](https://kenney.nl/assets/board-game-icons), [Game Icons](https://kenney.nl/assets/game-icons) | CC0 | `assets/medals/` |
| HUD ability icons | Kenney, [Game Icons](https://kenney.nl/assets/game-icons), [Mobile Controls](https://kenney.nl/assets/mobile-controls) | CC0 | `assets/hud_icons/` |
| Weapon icons | Jestan, [The Ultimate Weapons Pack](https://jestan.itch.io/weapons-pack) | CC0 1.0 (per the itch.io page; the licence file in the zip is outdated) | gs-ui, `addons/gs_ui/icons/jestan/CREDITS.md` |
| Older weapon silhouettes | Rendered from Kenney weapon models by `tools/build_weapon_icons.sh` | CC0 | `assets/weapon_icons/` |
| Weapons (models, sounds, art) | [fc-weapons](https://github.com/zees-games/fc-weapons), which credits its own sources | see fc-weapons | fc-weapons |
| Built-in map surfaces (Bricks097, Concrete047A, PaintedPlaster017, Concrete034, Metal063, Planks039) | [ambientCG](https://ambientcg.com), Lennart Demes and contributors | CC0 1.0 | `assets/surfaces/`, details in `assets/surfaces/CREDITS.md` |
| Footsteps, landings and gear | Freesound recordists | CC0 | gs-audio, `addons/gs_audio/stock/CREDITS.md` |
| Ambience beds | Generated by gs-audio | none (synthesized) | gs-audio |
| Mood ambience under each map | OpenGameArt recordings, each author listed in [gs-audio's moods credits](https://github.com/gamespice-platform/audio/blob/main/addons/gs_audio/stock/moods/CREDITS.md) | CC0 | gs-audio |
| Map toys | Meshes made in code by gs-props; sounds by Kenney | CC0 | `addons/gs_props/toys/sounds/CREDITS.md` |
| Stomp sound | Synthesized at run time by gs-audio's `GSAudioSynth` | none (no recording) | gs-audio |
| Combat surf and deathmatch maps | Other people's work, shared with credit. Each map's author, original page and licence as stated there (often none) are in `maps.json` / `licence.json` | as stated by each author | [fc-surf-dm-maps](https://github.com/zees-games/fc-surf-dm-maps), [fc-dm-maps](https://github.com/zees-games/fc-dm-maps) |

The maps are published under the CDN's credited-community-map exception, not as our own work. This repository carries none of them; each map is its own pack. `fc_maps` names the author beside each map.

**If you made one of these maps and want it removed, open an issue on the repository that holds it and it is taken down.**

## License

MIT. See [LICENSE](LICENSE).
