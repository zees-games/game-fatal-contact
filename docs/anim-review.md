<p align="right"><a href="README.md">← Back to docs</a></p>

# Animation review

How to find and fix glitches in fc-weapons' first-person and third-person animations (reload, draw, holster, fire, arms) and the avatar's locomotion by looking at them. A check can only flag a problem; the sheets and clips are what you judge. The question for every clip is: **does this look like a real game?**

This was the pilot of the family's visual QA loop and now runs on it: gs-game's visual QA harness (gs-game `docs/visual-qa.md`) holds the views (`GSGameVisualQaViews`), the shot tool that makes the sheets and clips, the driver that routes the capture to a GPU box and the post tool. FC keeps only what knows FC: `tools/anim_review.gd` (the offline client, the weapon lab, the grip and muzzle numbers) and the report in `tools/anim_review.sh`. `tools/anim_review_shot.sh` and `tools/anim_review_post.sh` are one-line wrappers. Another game adopts the loop from the gs-game doc, never by copying these scripts.

## The loop

1. Capture: `tools/anim_review.sh . <weapon[,weapon]|all> [--anim reload_empty,draw] [--avatar] [--unarmed] [--wallrun] [--fps 60] [--frames]`, run as gamedev from the checkout or a `~/wt` worktree (`sudo -u gamedev env WT_ROOT=$HOME/wt tools/anim_review.sh . rifle`; the script puts gamedev's `bin` dirs on PATH itself). A run replaces only the named weapons' sheets; the others' stay. The default clips are idle, draw, holster, fire, ads, reload_empty, reload_tactical, sprint and inspect; `--avatar` adds avatar_walk, avatar_strafe, avatar_run, avatar_crouch, avatar_crouch_walk, avatar_jump, avatar_back (backpedal) and avatar_death (shot from the front, the body falling; the player moving with the weapon held, driven through the real input actions). `--unarmed` adds unarmed_stand, unarmed_walk and unarmed_run: the weapon is put down at once (`GSWeaponArsenal.empty_hand`), so the first person is the bare fists (gs-player-char API 79) and the outside views the figure's unarmed run and sprint pump; a clip with a weapon in hand on any frame is `missing`. `--wallrun` adds avatar_wallrun_left and avatar_wallrun_right: a wall box is added to the player's movement body (the client predicts with the server's collision, so a physics wall would not stop it) along the clearest axis, and a sprint and jump beside it start FC's auto wall run with empty hands (the weapon is put down first and drawn again after, so the wall-side hand is free to reach), with both outside views moved to the open side, away from the wall; the clip is `missing` if no frame was on the wall.
2. Read `screenshots/anim_review/report.md`: one row per weapon and clip with PASS, FAIL, N/A (the weapon has no such clip: no magazine, no sights) or MISSING (fc-weapons below API 21, which has no inspect), the failing metrics with their frame numbers, and the paths of the three sheets and the clip.
3. Real match first: `tools/real_match.sh --weapons <weapon>` plays the real client on a real map (HUD, first person, behind-right, overview) and judges each weapon, writing `screenshots/real_match/<map>_<mode>_<tier>/<weapon>/judge/verdict.json` (`--review <key>` records it with `nightly review verdict`). The lab scenes below are the fallback (`--lab`). Judge the lab capture with a fresh judge, never by your own reading: `bash addons/gs_game/tools/gs_game_visual_judge.sh --no-arms --clips screenshots/anim_review --only <weapon> --anims <clips> --capture 'tools/anim_review.sh . <weapon> --anim <clips>'` (output in `screenshots/anim_review/judge`, where step 7's post tool reads `verdict.json`; `--capture` recaptures every pass, so each of the three passes sees fresh frames; gs-game `docs/visual-qa.md#the-judge-loop`). It builds full-resolution stills and a delta strip for every camera and writes `verdict.json` from the rubric (gs-game `docs/visual-judge-rubric.md`). The report's PASS/FAIL is only a pre-filter.
4. Fix each defect in `verdict.json` where it lives: the weapon pose and rig in fc-weapons (`view/aw_weapon_pose.gd`, `view/aw_view_model.gd`, `runtime/aw_weapon_rig*.gd`, the art row in `aw_weapon_art.gd`), the arms and grip in gs-player-char (`GSPlayerViewArms`, `GSViewGrip`), or one weapon's numbers in its def. Never fix a defect by moving a camera or cropping. Work in a `~/wt` worktree of that addon with a board claim, and link the worktree's addon into your game worktree for the run.
5. Capture again and judge again with a new judge. Repeat until the judge exits 0 (production_ready). There is no round cap. If you must stop with defects open, rerun the judge with `--give-up`: it files one nightly item per open defect and exits 3.
6. Run the game's suites (`./game.sh test`) once before committing an addon change.
7. Record what the judge saw as nightly notes on the item you work, and post the judged clips to a review item (the post tool refuses a clip with no passing or filed verdict, and posts the verdict as its look text): `tools/anim_review_post.sh <review-key> --variant before [--fails]` before the fix and `--variant after --only <weapon> --anims <clip>` after it, so the owner sees the pair. Create the item once per pass (`nightly review new "FC animation review <date>" --key fc-anim-<date>`).
8. File a nightly item per weapon for anything left, naming the clip, the frame numbers and the sheet. Never leave a finding only in a doc or a commit message.

The loop is recursive: a fix is done when a fresh judge says production_ready on the re-captured clips, not when the metric passes and not when the author thinks it looks right.

## What it captures

`tools/anim_review.gd` extends `tools/weapon_lab.gd`. For each weapon the offline client is built, the weapon is put in hand on a flat floor, and each clip is played at a fixed rate, 60 frames a second by default (`--fps`, at least 15; the clips' timings are written for 30 and scale, so a clip covers the same seconds at any rate). Every frame saves three images:

- first person: the client's own camera, the arms and the view model, with your own body left out;
- third person: a fixed camera 2 m behind and to the right of the player, looking at the waist, showing the whole figure with the gun in its hands as other players see it;
- opponent: a fixed camera 4 m in front and slightly to the side at eye height, looking back at the player, as the enemy sees the muzzle flash and the hands.

`tools/anim_review_shot.sh` (gs-game's `gs_game_visual_qa_shot.sh`) turns the frames into contact sheets with ffmpeg (`<clip>_fp_sheet.png`, `_tp_sheet.png`, `_op_sheet.png`): 15 cells a second (every fourth frame at 60 fps), eight to a row, each cell labelled `#<frame> <seconds>s`. It also writes one clip per animation, `<weapon>/<clip>.mp4`: the three views side by side (1920x540), every frame, at the capture rate, with the frame index burnt in. The frames themselves are deleted.

The nightly review viewer plays a posted clip at its own rate and steps one frame per 1/fps (read from the file; `anim_review_post.sh` also posts it as the `fps` metric). A browser shows at most the display's refresh rate, so a 60 fps clip plays at full rate on a 60 Hz or faster screen; step frame by frame for anything finer. Sheets show 15 frames a second: a one-frame pop at 60 fps can fall between cells, which is what the clip and the per-frame table are for.

A draw or holster is a real switch (`GSWeaponArsenal.select`, the holster then the deploy, as a slot key does), never `equip`, which is the spawn hand-out and swaps instantly. The draw starts from another slot (often a grenade), so its first frames show that weapon going down.

## Where it runs

- `anim_review.sh` calls gs-game's `gs_game_visual_qa.sh`, which hands `tools/anim_review_shot.sh` to a GPU box (staging or staging02) with `gpu.sh shot --route --pull <clips dir>`, which needs gamedev's box key and brings the sheets and the clips back; when no box takes it (exit 75) it runs through `heavy` here. gpu.sh may print "could not copy the frames back" because the frames are already deleted; the sheets still arrive.
- If rsync cannot write into `screenshots/`, make the folder writable for gamedev first (`chmod -R a+rwX screenshots`).
- `--soft` keeps it on the local machine with software rendering. On dev02 that build crashes (signal 11 in llvmpipe), as `weapon_lab.gd` does too, so use the GPU route.
- One weapon with one clip takes 1 to 3 minutes; every weapon with every clip takes much longer. Run it in the background and poll.

## Every animation of every weapon

`tools/anim_review.sh <game-dir> <weapon[,weapon]|all> --all` is the acceptance run for a weapon: one command plays every animation on the client's own player and view model, with no per-weapon scene to write. The list comes from the catalogue and the attachment catalogue (`tools/anim_review_all.gd`), so a new weapon or attachment is covered the day its row lands. Usage and how to read the report are in fc-weapons `docs/weapon-animation-review.md`.

## Scene matrix

`godot --headless --path . --script res://tools/anim_review.gd -- --list` prints the plan without loading the game: one `VISUALQA_PLAN` row per weapon and clip, `fp_<clip>` and `tp_<clip>`, and an n/a row with the reason for a clip a weapon has none of (`tools/fc_clip_rules.gd`: no magazine, no sights, no cycle). gs-game's gate reads it with the other capture tools' plans:

    bash addons/gs_game/tools/gs_game_scene_matrix.sh --preset tools/scene_matrix.preset.json

It exits 0 only when every catalogue weapon (first person, third person, real match, carry), avatar body, head (20), crest (2), team body and monster (the `npcs/fc_*.tscn` roster, read by the preset, not by the capture script) has a scene for every clip, or a waiver with its reason, and writes `tools/scene_matrix.json`.

## Smoothness

gs-game's `gs_game_anim_smoothness.gd` judges a clip's bone rotations frame by frame: `smooth_pop` (a bone turning far more than its neighbours' steps), `smooth_snap` (a clip's last frame not meeting its first, for loops), `smooth_speed` and `smooth_bones` (bones the clip never reached). FC's animations are procedural, so the capture samples the rotations itself:

    sudo -u gamedev tools/anim_smoothness.sh <game-dir> [weapon[,weapon]|all] [--weapons-only|--avatars-only] [--soft]

`tools/anim_smoothness.gd` is `anim_review.gd` recording the first-person arms and the gun's turn (as the bone `weapon`) for each `fp_` clip and the player's body for each `tp_` clip, and prints an `ANIMSMOOTH` line per clip. `tools/anim_smoothness_avatars.gd` is `visual_qa.gd` with the same rows added to every avatar body and monster clip (they appear in the `VISUALQA` line). `fire`, `melee`, `bolt`, `throw` and `jump` use the checker's `fast` limits (`tools/fc_smoothness.gd`). The failing clips are printed and written to `screenshots/anim_smoothness/smoothness.md`. Both scenes have a plan for the scene matrix under their own preset, which writes its own manifest and leaves `tools/scene_matrix.json` alone:

    bash addons/gs_game/tools/gs_game_scene_matrix.sh --preset tools/scene_matrix_smoothness.preset.json -- --out .godot/scene_matrix/smoothness.json

## Hold lab: tuning how weapons are held

One command, run from the checkout or a worktree:

    bash tools/hold_lab.sh

It opens a window on a real match map (its lighting) with real avatar bodies, and drives the figure and view model through the match's own code: pick a weapon id, an avatar, a clip (idle, walk, run, crouch, aim, fire, reload, draw, throw) and a field, move x/y/z, then Save. Save rewrites `game/fc_hold_tuning_data.gd`, which the match reads at start: carry-class style fields (`STYLES`, third person, `high:<class>` for the match bodies) or one weapon's art fields (`ART`: view and world offsets, support grips).

Contact sheets of every weapon on several differently proportioned avatars, rendered on a GPU box:

    bash tools/hold_lab.sh --sheets [--only <id,id>] [--avatars swat,military,trooper,scout,kenney_a] [--clips idle,aim] [--views front,side,fp,behind]

Sheets land in `screenshots/hold_lab/sheets/`, one row per weapon and one column per avatar. Fix a class or a proportion first; nudge one gun only when the class is right.

## The metrics

Every frame is sampled just before it is drawn. Each clip's verdict, with every frame's numbers, is in `<weapon>/fp_<clip>_metrics.json` when the capture ran locally; the GPU route brings back only the sheets and the log, so every clip also prints an `ANIMFRAMES` line with the per-frame numbers. `anim_review.sh` turns those into `<weapon>/<clip>_frames.tsv` and prints the table for every failing clip (every clip with `--frames`): switch (`sw`), reload (`rl`) and deploy state, the weapon's swap id, and each frame's step from the previous one for the weapon, both hands and both forearms, plus hand error, intersection, near-plane and cut. A pop reported "at #n" is the step from frame n-1 to frame n.

| Metric | Fails when | What it usually is |
| --- | --- | --- |
| pop (`<part> jumps … m at #n`) | a hand, an elbow or the weapon moves more than 0.04 m in one frame (0.09 m in a fire clip, where each shot kicks the gun by design), and more than 3 times as far as in the frames on either side | a missing key, a pose snapping between two blends, a reload phase starting from the wrong place |
| turn (`weapon turns … deg at #n`) | the weapon turns more than 25 degrees in one frame, 3 times its neighbours | the same, in rotation |
| hand off grip | a hand more than 0.06 m from its grip point | IK not reaching, a grip point wrong for this weapon |
| forearm inside weapon | the forearm (elbow to just short of the wrist) more than 0.03 m inside one part of the weapon (receiver, scope, magazine); the air under a scope does not count | the hands placed too far forward or the weapon too close |
| arm through near plane | any visible arm point closer than the near plane plus the arm's radius | the arms clipped open at the screen edge |
| gun held far out | the settled weapon (no swap, deploy done) more than 1.0 m in front of the eye in camera space | the view model's `hands_depth_comp` giving a narrow `viewmodel_fov`'s size back as distance (`cl_fp_hold_depth`), so the gun draws small behind arms a quarter metre away |
| weapon through near plane | the weapon cut more than 0.005 m by the near plane | a muzzle or stock poking through the camera |
| wrong hand | the left hand nearer the main grip than the right by more than 4 cm for more than 2 frames (the left hand working a magwell beside the grip comes within 3 cm; mirrored arms are 15 cm or more apart) | mirrored arms, a swapped grip |
| T-pose | the upper arm straight out sideways and level in a frame, for an arm with some of its forearm on screen (the free arm of a one-handed weapon hangs out of view) | IK not applied, a missing skeleton pose |
| weapon drawn without arms | the model shown, not scoped, with no arms holding it, for more than 3 frames | the arms losing the weapon after a swap |
| no draw / holster motion | the deploy fraction never goes below 0.9 in a draw or holster | an instant swap with no animation |
| muzzle in front / inside / beside the gun | in a settled fire frame, the muzzle point (where the flash and tracer start) more than 0.10 m in front of the barrel's end, 0.10 m back inside the gun, or 0.03 m beside its outline, measured against the view model's mesh bounds in camera space | a muzzle offset in the def or the art table that does not match the model, a model swapped without its muzzle |
| avatar did not move | a walk, strafe or run clip moved the player less than 0.5 m | input not reaching the controller, the player stuck in the floor |
| tp body pop | gs-core's `GSClipMetrics` bone pop on the third-person figure | the body snapping between animations |
| off-hand grips nothing (reported only) | a two-hand grip's support point more than 0.30 m (measured: median 0.125, p90 0.27 over 197 clips) from every part of the held gun (the holder: gun, magazine, sights) in more than 3 steady frames | a support anchor in the air, the off hand closing on nothing (footage review theme D) |
| weapon turned sideways/vertical | a settled hip frame of an idle or fire clip whose gun spans more than 1.5 times as far across the screen (x or y) as it runs into it; knife, fists and grenade are not judged | a model imported a quarter turn off, a bad view offset |
| weapon fills the view | a settled hip frame of an idle or fire clip whose gun's projected box covers more than half the screen | an oversized stock, drum or glove, a model at the wrong scale |
| flat untextured model | idle and fire clips: no surface of the gun has a texture or a non-standard material | a placeholder colour (the flat-blue SMG) |
| placeholder primitive mesh | idle and fire clips: a part of the gun is an engine primitive (box, cylinder) | a stand-in (the grey-slab derringer) |
| part floats | idle and fire clips: a part of the holder (scope ring, magazine) more than 0.02 m from every other part | a floating scope ring or magazine |
| second weapon-sized mesh | idle and fire clips: a visible mesh in the view model outside the holder longer than half the gun | a second gun drawn beside the held one (the double minigun) |

The last seven rows are the model checks (`tools/fc_view_model_checks.gd`): they measure the weapon model's own faults the footage review found by eye, and fail the clip so it shows in the report. Fixing a model belongs to the models lane, not here. `support_off` (the off-hand target's distance from the gun) is reported, not failed, until its limit is calibrated: the palm target sits off the surface, so a hand on the handguard read 0.06-0.2 m. The per-frame `across`, `screen` and `support_off` numbers are in the frames table; `float_gap` and `extra_len` are in the clip's worst numbers.

Thresholds are written per frame at 30 fps: a pop or turn limit halves at 60 fps (half the time between frames), and a frame count (wrong hand, hidden) doubles.

The pop checks skip the frame where the weapon node changes and the hands' regrip in the frame after it, so a swap is not a pop, and a hand jump off screen in both frames (the free hand of a one-handed weapon going to rest). A loop discontinuity shows as a pop where the clip wraps (idle, sprint).

## The defect checklist

Read the first-person sheet left to right as a flip book, then the behind-right and opponent sheets. Ask whether it looks like a real game, and look for:

- a cell that does not follow from its neighbours (a pop the threshold missed);
- the gun or a hand cut off at the edge of the screen;
- an arm passing through the gun, or a hand floating off it;
- the hands crossing to the wrong side, or a left arm holding the trigger;
- arms straight out (a T-pose), or arms with no gun;
- a reload that never takes the magazine out, or puts it back in the wrong place;
- a draw or holster with no motion, or a gun that ends somewhere other than where idle holds it;
- in third person, the gun out of the hands, held at the knee, or pointing away from where the player looks;
- clipping arms: a forearm or hand through the gun, the body or the camera;
- floating hands: a hand a few centimetres off the grip or the magazine it is meant to hold;
- finger grip: fingers through the grip, open in the air, or the trigger finger not near the trigger;
- wrong muzzle flash origin: the flash or tracer starting behind the barrel's end, inside the gun, beside it, or (opponent view) from the body instead of the gun;
- texture stretching: a texture smeared along one axis, a seam, a face with no texture, a material that is plain white or magenta;
- animation pops: one cell that jumps out of the motion, a loop that snaps where it wraps (idle, sprint, walk);
- in the avatar clips, feet sliding over the floor, legs not moving while the body moves, the gun dropping out of the hands while running or jumping, or the camera passing through the body.

Frame 0 of a third-person sheet can show the scene before the camera is placed; ignore it.

## The horde monsters

`tools/visual_qa.gd` (`tools/visual_qa_shot.sh`, a `GSGameVisualQaCapture`) records each monster in `npcs/` (grunt, gunner, brute, stalker) idling, walking, running a circle, attacking, taking a hit and dying (the capture drives the figure's swing, flinch and death, which the game's own NPC code does not), and each of the 20 heads and 2 crests on the stock body: the victim's eye, behind-right and the opponent view at 60 fps. Run it with gs-game's driver: `bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/visual_qa_shot.sh --fresh grunt -- --only grunt`, then read the sheets against the same checklist.

Every capture row also carries a `played` check: the figure's own `describe()` is sampled each frame and the clip counts only if it was the one playing for at least half the frames, so a fallback to idle fails instead of passing as covered.
