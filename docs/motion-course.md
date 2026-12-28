# Motion course

A fixed, scripted course played in a live match (a dedicated server process and the shipped client over UDP), filmed from the same cameras every run, so that two builds can be compared by clip and by number. It measures; it fixes no animation. Everything is in `tools/motion_course/`; nothing here runs in the game.

## What it plays

| Plan | Segments | Views |
| --- | --- | --- |
| Course (`course.gd`) | idle, walk, run, sprint, back, strafe, stop, turns standing and running, crouch, jump, run-jump, stairs up and down, slide, wall run left and right, wall jump, hit, death | front, side, follow, first |
| Weapons (`weapons.gd`) | per weapon: draw, idle, aim, fire, reload tactical and empty, switch, melee, as far as the weapon has them | front, side, follow, first (`--views first` for one) |

Bots obey the script instead of `FcBots.think`; the client's own player sends the same commands for the first-person view. Ticks are course ticks at 60 Hz. `melee` is the quick melee (the bash key), so a weapon without one has no melee segment: the knife's attack is its `fire`.

Each plan has a `VERSION`. Raise it on any change to what a bot does; `compare.py` refuses two different versions.

## Run it

```sh
bash tools/motion_course/live.sh --run NAME                   # the whole course
bash tools/motion_course/live.sh --run NAME --segments idle,walk   # some segments
bash tools/motion_course/live.sh --run NAME --lag 60 --loss 0.02   # through a lossy relay
bash tools/motion_course/live.sh --run NAME --weapons=knife,pistol # weapons plan (--weapons alone: all)
```

On the fleet, run it through `hv <worktree> local timeout 900 bash tools/motion_course/live.sh ...` (a software run: good for checking the tooling only). `MOTION_TIMEOUT` caps each process (900 s by default); the full course and the full weapons plan need more.

Output, in `screenshots/motion_course/<run>/` (git-ignored):

| File | Content |
| --- | --- |
| `<segment>_<view>.mp4` | 60 fps clips. A weapon segment `rifle/idle` is `rifle-idle_first.mp4` |
| `motion.json` | bone tracks of the client's drawn figures |
| `meta.json` | commit, plan, renderer, lag, views, and `clip_fps`, the rate each clip's frames were drawn at |
| `weapons.json`, `weapons.txt`, `timing.json` | weapons runs: weapon and hand numbers, their report, and the server's action times |
| `client.log`, `server.log` | both processes |

The last lines of `live.sh` say the achieved frame rate and whether the run is valid for comparison.

## Numbers and comparison

```sh
python3 -I tools/motion_course/report.py screenshots/motion_course/NAME
python3 -I tools/motion_course/compare.py --check screenshots/motion_course/NAME
python3 -I tools/motion_course/compare.py BEFORE AFTER [--all] [--fail-on-worse] [--force]
python3 -I tools/motion_course/side_by_side.py BEFORE AFTER [--out DIR] [--force]
```

`compare.py` refuses (exit 3) a run that rendered on software, drew under 50 fps (median of `clip_fps`), or has no `meta.json`. At a low frame rate semi-automatic taps merge and the drawn motion is not the game's. `--force` compares anyway; those numbers check the tooling, not the animation. `side_by_side.py` writes one before|after video per segment and view plus `index.html`; on refused runs the page has the videos and says why it has no verdicts.

## Visual judge

```sh
tools/motion_course/judge.sh screenshots/motion_course/NAME [--segments a,b] [--no-judge]
```

Run it as `gamedev`. It puts a segment's views side by side with filmstrip sheets and hands them to gs-game's visual judge (`judge/<segment>/verdict.json`). `--no-judge` builds the packs only and exits 1 (gs-game: packs are not a verdict). It refuses software-rendered runs and needs Godot's `Using Device` line in `client.log`.

## Record the baseline on a GPU box

Not recorded yet. As `gamedev`, after `gpu.sh queue` shows a free box with hardware rendering (gs-bootstrap `tools/gpu.sh`). `gpu.sh shot` executes the script, and `live.sh` is committed without its executable bit, so set that in git first:

```sh
gpu.sh shot --pull screenshots/motion_course <project> tools/motion_course/live.sh --run base-course
gpu.sh shot --pull screenshots/motion_course <project> tools/motion_course/live.sh --run base-weapons --weapons
```

Check each with `compare.py --check` and look for `Using Device` naming the GPU in `client.log`. Record the clean run twice and a lagged run (`--lag 60 --loss 0.02`) twice: the spread between equal builds is the noise, and the thresholds in `report.py` `METRICS` are guesses until it is measured.

## Known limits

- No run has been made on a GPU, so no clip is visual evidence yet and the judge has not judged live footage.
- The noise thresholds are unmeasured, so a `better` or `worse` near its threshold means nothing.
- The course films flat ground and one stair; no slopes.
- Checks: `check.tscn` (commands reach the bot, two runs move it alike) and `weapons_check.tscn` (the weapons plan), both under `tools/motion_course/`.
