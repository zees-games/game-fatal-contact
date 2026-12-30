<p align="right"><a href="README.md">← Back to docs</a></p>

Real-match review: the shipped client playing a real map with bots, captured on a GPU box (staging01 or staging02) for the visual judge.

`tools/real_match_shot.sh` runs `tools/real_match.gd`: `res://game/fc.tscn` offline with `offline_bots` 4, per tier (`default` = the build's own settings, `low` = fx 0, texture 0, render scale 0.5), per mode (`ffa`, `tdm`), per map, per weapon. Frames are first person (the window itself, HUD included, no crop), behind-right and map overview, in gs-game's `_frames/<weapon>/{f,t,o}_NNN.jpg` layout, item `<map>_<mode>_<tier>`.

Every weapon prints a `REALMATCH {json}` line: held id, drawn id (`view_model.equipped()`), the drawn model's name and the HUD's weapon name. `ok` false (HUD name not starting with the drawn model's name) fails the run.

    bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/real_match_shot.sh --out screenshots/real_match --fresh all --no-report -- --modes ffa,tdm --tiers default,low --map-count 2

`--weapons all` takes every catalogue weapon; `--actions fire,reload,draw,ads,sprint,jump,melee,crouch` drives each weapon through those actions in turn (one action every 5 frames, with the real input actions: `arena_fire`, `arena_reload`, `arena_aim`, `arena_bash`, `gs_fps_sprint`, `gs_fps_jump`, `gs_fps_crouch`, and a re-equip for the draw), so each is captured on the tick in the real FOV, view model, arms and map lighting. A weapon without the action (no magazine, no sights) is skipped with its reason. `--list` prints the plan (`VISUALQA_PLAN` rows per weapon and action) without loading the game, for the scene matrix gate (docs/anim-review.md, "Scene matrix"). `tools/render_carry.gd --weapon all` captures the third-person world model carried by each weapon, and lists as `tp_carry`.

`tests/fixtures/owner_bootstrap/{1,2,3}.png` are the owner's bootstrap screenshots (navy dotted arms, oversized rifle, REVOLVER HUD with a rifle drawn, one hex wall texture); the judge must call all three wrong.

## Avatars

`bash tools/real_match.sh --avatars [--modes ffa,tdm] [--tiers default,low] [--map-count 2] [--no-judge]` runs `tools/real_match_avatars.gd` (it extends `real_match.gd`): bots wear each team body (`fc_swat`, `fc_military` from fc-player-classes), the player joins the side wearing it (TDM) or the FFA deal is reordered to pick it. Per body: `f_` first-person arms, `t_` orbit around a living bot wearing it, `o_` opponent view. Each body prints an `AVATARMATCH {json}` line (worn key vs `FcTeamBodies.wear_key`, mesh count, flat-material count, drawn height, feet offset, upright, HUD weapon label); `ok` false fails the run. So does a clip whose `AVATARHOLD` line says a frame had no rifle in both hands, or whose first-person arms were never measured (`REALMATCH_ARMS`, gs-game docs/real-match.md "Arms gate"): the judge is not started then. After that it writes `verdict.json` with `asset: fc-player-classes/<body>`, which `lib/assets-verdict.mjs` ingests into the Nightly asset score.

Known first-run findings (dm_box, TDM request): fc_swat and fc_military both measure 1.37 m drawn (re-measured 2026-12-03: the game's 72-unit stand height, not the 1.8 m of classes.json; the pack glbs are 1.21 m and 1.05 m tall and the figure fits them, model scale 1.136 and 1.302, skinned rest pose = bind pose); the orbit view shows the spawn-protection bubble over the body, so wait it out before framing.

## Deaths

`bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/real_match_avatars_shot.sh --out screenshots/real_match_deaths --fps 20 --require-gpu --no-report -- --deaths --maps dm_box --modes ffa --bots 8` kills bots standing, running, jumping, dropping 0.6 m and on stairs, and films each body from two sides. Each clip prints a `DEATHMATCH` line: the part that met the floor first, how upright the trunk was then (`first_up`, 1 = standing), how far a joint opened (metres), the fastest turns (rad/s), and how the body ended. `killview` and `killcam` replay the player's own death in the air and fail when two frames in a row show it running there. `--cases` and `--takes` pick what is filmed. `motion` in that line is how evenly the joints turn, measured from the drawn parts (`tools/ragdoll_motion_meter.gd`): the change in a joint's turn from tick to tick, rad/s; `--rows` prints every tick.
