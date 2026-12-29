Every third-person avatar animation in Fatal Contact, with its verdict. Nightly `fc-avatar-anim-production-1` is done when every row is `ready`, checked on rendered footage, and accepted in a real match.

| Verdict | Meaning |
| --- | --- |
| ready | looked at on rendered frames, no defect found, fresh judge passed |
| not ready | a defect was seen on frames (or measured, marked "measured") |
| unseen | no rendered footage of it was looked at |

No row is `ready`. No row is `unseen` either: each was looked at on at least one of these sets of footage.

| Footage | What | Where |
| --- | --- | --- |
| Live course | baseline `e7d162b9`, a real match: `clean1` course segments and `weapons` | `~/footage/motion_course/2026-12-26-baseline-e7d162b9/` |
| Live course, RTX 3090 Ti | `d2685585` package without the capture fixes below (job `j261227-3050b8e397cb`), 72 clips at 1080p | `~/footage/motion_course/2026-12-27-desktop-prefix/` |
| Gallery | `d2685585`, one bot, one sheet per clip (53 sheets), no map, vehicle, ladder or water drawn | `~/footage/motion_course/2026-12-27-gallery-d2685585/` |
| Melee and throws (melee2) | 2026-12-28 gallery before and after, live knife, pistol and smg; needs gs-sim API 238 and the matching gs-player-char | `~/footage/motion_course/2026-12-28-melee2/` |
| Shoes and pitch check (anim-verify) | 2026-12-28 gallery on staging: aim pitch, wall run left and right, wall jump, slide, launch; `before` (older gs-sim), `base-current-source`, `after` (gs-sim `76597319`) | `~/footage/motion_course/2026-12-28-verify/` |
| Breath and shrug (anim-breath) | 2026-12-28 live match on staging, `before` and `after`, 14 clips each: idle and hits with rifle and pistol, idle with knife, burst, hit while running; made with a throwaway course, weather differs between the two | `~/footage/motion_course/2026-12-28-breath-shrug/` |
| Aim pitch and sights (anim-aim) | 2026-12-28 gallery on staging, before (`anim-aim-base`) and after (`anim-aim-b2`): rifle, pistol and sniper looking level, up and down, still and running, from the hip and down the sights, plus one hip shot (shotgun) | `~/logs/fc-motion/` |
| Minigun hold and look up (anim-minigun) | 2026-12-28 gallery on staging, before (`base-*`) and after (`fin-*`, `low-p1`, and `up3-*` for the look up): two stock people, SWAT and military, front and side; made with an older addon set | `~/claude/wt/anim-minigun-out/frames/` |
| Idle and hits (anim-idle) | 2026-12-28 gallery on staging, before (`base-*`) and after (`fix2-*` for the idles, `fix3-*` for the hits): stock people, SWAT and military, front and side; made on gs-sim `21571386` plus the change, before planted feet landed | `~/claude/wt/anim-idle-out/frames/` |

Gallery sheets were judged from 8 samples per clip on the front and side views. Not looked at: the back and head-follow views of the gallery, `clean2`, `lag1`, `lag2`, the first-person and most follow views of the course, the team bodies (SWAT and military; the footage is the stock person FFA draws), and death or gibs on the gallery beyond one ragdoll fall. Of the 3090 Ti set, only the side views and the death and hit clips.

Across rows with a gun, the upper body does not follow the legs, and bots move identically to each other. The older note that the gun covers the face no longer holds for rifle, smg and shotgun carries on current main; rows not marked "current-main gallery" describe older builds.

## Standing and moving

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Idle | not ready | 2026-12-28 gallery on staging (anim-idle), needs gs-sim API 319 and gs-player-char API 197: breath is uneven instead of a 1 Hz metronome, the head looks about, the weight shifts, empty hands hang at the sides instead of a mirrored A-pose, and people differ. Looked at: rifle, empty hands and pistol, front and side, one stock person, SWAT and military (pistol: SWAT only). Open: SWAT and military hold an empty hand stiffly at the belly from the side; the pistol idle barely moves at gallery distance; in the pistol side view of an earlier live match a second pistol floated behind the held one, cause unknown. Not looked at: knife, follow and first-person views, a live match with this change; no fresh judge | arms, body |
| Walk | not ready | legs cycle, upper body and arms frozen | arms, body, legs |
| Run | not ready | upper body frozen; planted feet slide 1.2 to 2.0 m/s (measured); hips never twist or sway | legs, body |
| Back pedal | not ready | reads as a forward run; feet slide (measured) | legs |
| Strafe left and right | not ready | upper body identical to forward; feet slide (measured) | legs, body |
| Sprint | not ready | the best pose (rifle lowered to the chest, lean), but feet slide (measured) | legs |
| Stop | not ready | upper body frozen; both feet leave the floor (measured) | legs, body |
| Turn 90 and 180 | not ready | the body turns as one rigid unit with little stepping | legs, body |
| Run with 180 turn | not ready | upper body frozen | body |
| Crouch idle and crouch walk | not ready | 2026-12-28 gallery on staging (anim-idle): the crouch with a rifle reads as a crouch and breathes. Open: with empty hands the figure stares at the floor and one hand sits behind the body (also without this change). Crouch walk not looked at again; no fresh judge | legs, arms |
| Jump | not ready | tiny, upper body rigid, no arm reaction; knees snap about 110 degrees (measured) | legs, body |
| Running jump | not ready | legs split, upper body frozen; left upper arm rolls 163 to 168 degrees in one frame on landing (measured) | arms, legs |
| Land | not ready | slight dip only; both feet leave the floor afterwards (measured) | legs |
| Stairs up and down | not ready | upper body frozen; left upper arm roll and feet off the floor (measured) | arms, legs |
| Slide | not ready | 2026-12-28 (branches `anim-wall4` of gs-player-char and gs-sim, not landed; both are needed). Reproduced headless: a survived hit left the gun-idle overlay at double strength, so a slide after a hit leaned 28 degrees with the head 68 up; after the fix 16 and level. Without a hit: 15 back, head 25 up before, 2 after. That a hit came before the bad live slide (39, head 77 to 80) is inferred, not confirmed. The fix has NOT been seen live or on rendered frames; no fresh judge | legs, body |
| Wall run left and right | not ready | 2026-12-28: clip unchanged; seen on both walls in one live match with the original fix `af95039` (36.5 fps, marked invalid for comparison), contact sheets only: no obvious defect; no fresh judge | legs, body |
| Wall jump | not ready | 2026-12-28 (on branch `anim-wall4` of gs-player-char, not landed): landing keeps the soles level and above the floor, measured by `people_selftest`; the original fix `af95039` seen in one live match (36.5 fps, marked invalid for comparison), contact sheets only: no obvious defect; the ported version not seen live; no fresh judge | legs, body |
| Dash | not ready | one deep lunge sample, the rest is a plain run (current-main gallery) | body |
| Launch | not ready | 2026-12-28 (on branch `anim-wall4` of gs-player-char, not landed): the toe no longer points down and the body no longer sinks on landing, measured by `people_selftest`; not seen in a live match; no fresh judge | body |
| Swim | not ready | gs-sim level 237, gallery frames: rifle lies along the back, muzzle to the feet, clear of the head and body; feet keep their shape; no fresh judge, not seen in a live match | legs, arms |
| Ladder climb | not ready | gs-sim level 237, gallery frames: rifle on the back, hands and feet alternate on the rungs; still sits a little, and the feet end slightly short of the rungs from the side; no fresh judge, not seen in a live match | legs, arms |
| Prone and crawl (downed) | not applicable | downed is off in Fatal Contact (`game/fc_effects.gd`) | none |

## Hits and death

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Hit reaction | not ready | 2026-12-28 gallery on staging (anim-idle), needs gs-sim API 319 and gs-player-char API 197: the body used to snap down in one frame, pop back and play a second beat at 0.65 to 0.9 s, the same each time, with empty hands thrown up to a T-pose. Now the head and chest jolt back, the shoulders ride up and it settles by about 1 s; each hit and each person differs, and a burst no longer restarts it. Looked at: single hits with rifle and empty hands, two stock people, SWAT and military; pistol on one stock person; crouched on one stock person, SWAT (rifle) and military (empty hands). Open: in a burst with empty hands one arm still swings out about 40 degrees and back (SWAT worst); the rifle hit is faint on SWAT; hips and feet do not react. Not looked at: running, hit direction, a live match with this change; no fresh judge. A connected client plays the flinch through `FcHurtVoices` and `flinch_seen` | body |
| Death, live match | not ready | ragdoll works (seen on a second bot at the frame edge in `hit_follow`, 3090 Ti set: collapses at the knees, drops the gun, lies), not filmed close up: the `death` clip's cameras follow the victim to its respawn | body |
| Ragdoll (gallery) | not ready | falls and lies on its back, but the gun stays glued to the hand and the legs stay straight with no crumple; the live fall above does not show either defect | body |
| Gibs | not ready | branch anim-react2, gallery frames: the black capsule piece is gone and the piece cuts are lidded; an arm piece still flies beside the head (reads as a stray hand); the body stump has no cap; a body with a material override stays hollow | body |

## Weapons

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Holding: rifle, smg, pistol, shotgun | not ready | rifle, smg and shotgun carried at chest to chin, clear of the face from the side; pistol held out two-handed below the eyes; upper body frozen when running (current-main gallery) | arms |
| Holding: sniper | not ready | thin, held out at the chest with arms extended, upper body frozen when running (current-main gallery) | arms, body |
| Holding: minigun | not ready | 2026-12-28 gallery on staging (anim-minigun), no defect left at the hip: the gun sits on the body's middle line and the support hand holds the housing's left side, so the forearm no longer crosses the belly. Looked at front and side: two stock people, SWAT and military, standing, walking, running, looking up and down. Open: down the sights in a steep look down the gun swings into the legs (one stock person did so before the change too; SWAT's before not compared); the stock grip was lowered 2 cm after most frames, filmed again on one person (`low-p1`); no fresh judge, no live match, crouch not looked at | arms |
| Holding: launcher | not judged | not looked at since the older note; no judge run | arms |
| Aim pitch up and down | not ready | 2026-12-28 gallery on staging (anim-aim), needs gs-sim API 264 and gs-player-char API 193: the ready stance took only half the look, so the gun stayed near level. Now a look 69 degrees up or down brings the gun up to the aim stance and holds it (measured muzzle: rifle 51 to 57 up and 57 to 64 down, pistol and sniper 63 to 67; rifle was 5 up). Looked at: rifle, pistol, sniper, still and running, front and side. Later that day (anim-minigun) the unfired rifle, smg, lmg and shotgun were set to come up less in a look up (`LOOK_RAISE` 0.3, was 0.8; a shot still brings 0.8), because the hands and the gun hid the face: the eyes are now clear on a stock person and on SWAT, and the muzzle stops well short of the look (about 25 to 40 degrees by eye, not measured). Open: on SWAT the smg and lmg still cross the mask and chin, on a stock person the lmg touches the mouth. Not looked at: a live match; no fresh judge | body, arms |
| Aim down sights | not ready | 2026-12-28 gallery on staging (anim-aim): rifle, pistol and the sniper's scope come to eye height and stay there, still and running, level and looking up or down. Not looked at: smg, lmg, team bodies, a live match; no fresh judge | arms |
| Draw and switch | not ready | rifle to pistol and back now filmed: the gun lowers to the hip and the other comes up; no stow to the back visible (current-main gallery) | arms |
| Fire: rifle, pistol, shotgun | not ready | rifle muzzle climbs about 15 to 20 degrees, no body kick (current-main gallery); pistol and shotgun not re-looked at | arms, body |
| Reload: rifle, pistol, smg, sniper | not ready | off hand works at the magazine, clear of the face; dropped magazine seen on pistol, smg and sniper; hand detail not judged (current-main gallery) | arms |
| Reload: shotgun | not ready | hand works under the gun, clear of the face; no readable shell (current-main gallery) | arms |
| Reload: minigun | not ready | hand at the ammo box and a visible box swap; hand detail not judged (current-main gallery) | arms |
| Reload: launcher | not ready | gun lowers slightly, hand at the rear, little motion (current-main gallery) | arms |
| Reload: bullpup, revolver (live course) | not ready | hands return to face height mid-reload, magazine barely visible | arms |
| Reload: lmg | not ready | no motion in the first 5 s of the live clip; the rest was not viewed | arms |
| Crouched reload | not ready | crouched, gun low, hand works; detail not judged (current-main gallery) | arms |
| Gun bash (pistol, smg, sniper, minigun) | not ready | now shows in third person, live match too (pistol, smg): wind-up, torso and pelvis drive in, settle. Open: at the peak the support arm stretches past the fore-end on smg (the short left arm cannot reach a long gun's swing), no lead-foot step, sleeve flange shows behind the shoulder, minigun hands hidden by the model (melee2) | arms, rig |
| Knife slash and stab | not ready | weight now shifts over planted feet with anticipation and follow-through (melee2 gallery; side view of a live match). Open: sleeve flange pokes out detached behind the shoulder, the open off hand lies across the body, no step | arms, rig |
| Punch | not ready | hips and torso now drive it (melee2 gallery). Open: open hand, not a fist, crossing in front of the chest; sleeve flange; no live-match punch filmed | arms, rig |
| Frag throw and knife throw | not ready | frag now has a wind-up, weight transfer and follow-through, distinct from the knife flick (melee2 gallery). Open: sleeve flange, no step; no live-match throw filmed | arms, rig |

## Seats and emotes

In the gallery-d2685585 footage every emote plays with the rifle still in hand, so the gun waves or passes through the body, and each one snaps back to the aim pose. Current gs-player-char puts the rifle on the back (seen on the sit, nod, shrug, cheer, clap, bow, salute, thumbs up and dance sheets).

Second film attempt, 2026-12-28, for the emote rows below: 0 clips, so no verdict moved. FC main did not compile against the addon mains of that day. A scratch build on `rust-all-merged` aborted in the client (`cover_shell_hud` was passed a typed Dictionary), and with that patched the kernel killed the observer: two drawing clients and a server need about 12 GB and staging has 15 GB. Not seen in any match yet: a shot ending the dance, the first shot leaving the back, the gun at the start of the cheer, the sling on the woodland and SWAT backs. No player can ask for shake head (it is not in `STARTER_KINDS`); `emotes.gd` plays it on the observer's figure, not yet run to a clip.

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Vehicle passenger seat | not ready | real match on omaha-v2: the motorcycle pillion rider now sits (thighs forward, knees bent, feet at the pegs); the humvee is closed so its passengers could not be seen; tank, helicopter and gunboat seats not filmed | legs, arms |
| Vehicle driving | not ready | vehicle_play on omaha-v2: the motorcycle rider's fists are now on the handlebars (needs the fc-vehicles grips row released); humvee driver not visible; humvee gunner now stands in the hatch, roof at the waist, hands on the gun (the figure's floor lift had stood them on the truck's own hull box whatever the seat height; a rider's lift is off, seat unchanged); driver's own third-person camera now shows the full body with its head; no judge run | arms, vehicles |
| Cheer (podium winner), thumbs up | not ready | live capture with a second client, 2026-12-28 (front, side, first person): cheer is a nearly static V and the gun is still in the raised hand as it starts; thumbs up is a raised forearm, the thumb cannot be made out at capture size; both end on walking and on a shot; podium not filmed. Fixed in gs-player-char 195 as judged on preview renders only, 2026-12-28; not filmed again from a second client (cheer pumps both fists, thumb reads as up); podium and the gun in hand at the start not seen | arms |
| Clap (podium others) | not ready | live capture with a second client, 2026-12-28 (front, side, first person): forearms come up in front but no sampled frame shows the hands meeting; ends on walking and on a shot; podium not filmed. Fixed in gs-player-char 195 as judged on preview renders only, 2026-12-28; not filmed again from a second client (hands meet and part); podium not filmed | arms |
| Salute | not ready | live capture with a second client, 2026-12-28 (front, side, first person): elbow and forearm now read as a salute, but the hand sits in front of the eye, not at the brow, and the left arm drifts outward near the end. Fixed in gs-player-char 195 as judged on preview renders only, 2026-12-28; not filmed again from a second client (hand at the brow on both bodies) | arms |
| Bow | not ready | live capture with a second client, 2026-12-28 (front, side, first person): arms now hang through the fold and it reads; the rifle lifts with the back; no fresh judge | arms, body |
| Dance | not ready | live capture with a second client, 2026-12-28 (front, side, first person): arms swing but the legs hold one deep half squat, robotic; still dancing after a shot (walking ends it). Fixed in gs-player-char 195 as judged on preview renders only, 2026-12-28; not filmed again from a second client (the legs step and the hips move); the dance ending on a shot needs gs-sim 314 and is not seen yet | arms, legs |
| Sit | not ready | live capture with a second client, 2026-12-28 (front, side, first person): seated on the ground, feet down, hands at the knees, no pose defect seen; the rifle floats clear of the back on the woodland character; no fresh judge. Fixed in gs-player-char 195 as judged on preview renders only, 2026-12-28; not filmed again from a second client (no pose change; the slung rifle sits at a distance set per body, needs gs-sim 314) | legs, arms |
| Wave, nod, shake head, point, shrug, arms crossed, hands on hips | not ready | live capture with a second client, 2026-12-28 (front, side, first person): point, arms crossed and hands on hips read, no pose defect seen; nod is subtle; wave swings the whole straight arm; shrug holds the arms straight out like a T-pose; shake head not filmed; no fresh judge. Fixed in gs-player-char 195 as judged on preview renders only, 2026-12-28; not filmed again from a second client (wave bends at the elbow, nod is deeper, shrug raises bent arms); shake head not judged | arms, body |

## Re-check, evening of 2026-12-27

Rows for standing poses, holds, aiming, firing, reloads, draw and switch, dash, launch, swim and wall moves were checked again on a gallery of main `a9051dd9` (natives built from gs-sim `1087f423`, not the pinned v0.2.64). Rows owned by the legs, melee and throws, and reaction, seat, emote and death lanes were not. No verdict changed: every row is still `not ready`, and no fresh judge ran.

| Footage | What | Where |
| --- | --- | --- |
| Gallery of `a9051dd9` | 80 samples per clip, 8 views | `~/footage/motion_course/2026-12-27-gallery-a9051dd9/` |

Sheets were judged as reduced montages, so finger and hand detail was not judged. Not looked at: live-match footage, team bodies, bullpup, revolver and lmg reloads, pistol and shotgun firing, the ADS and moving-fire clips, and most back and close views.

`headless_figure_reload`'s 21 failures came from the native reload choreography added that day (gs-sim API 215, `reload_kind`): with it off the suite passed. Sidearms now keep the plain magazine path (the revolver has no charging handle) and the long guns' reload grip sits 5 cm lower. The frames of this change were not looked at.

## Body shaping on by default, 2026-12-28

`avatar_body_shaping` is on (needs gs-sim API 233). The waist counter-bends the pelvis sway, so the shoulders and head stay in their hit zones: 0 of 264 cases with misses (6 avatars, 4 seeds, 11 cases). Verdicts above are unchanged: no fresh judge ran.

| Drawn motion (degrees) | Off | On |
| --- | --- | --- |
| Head yaw range, run and strafe | 22.4 | 0.7 |
| Torso yaw range, run and strafe | 37.7 | 12.5 to 12.7 |
| Hip yaw range, run | 0 | 13.6 |
| Hip yaw mean, strafe | 0 | -14.7 |
| Difference between two bots | 0.00 to 0.01 | 2.8 to 3.5 |

At gallery distance the change is small in stills (idle, run, strafe, moving fire looked at); it was not judged in video or in a live match. Overlapping start and settle was not measured. The pelvis sway may move planted feet.

## How to film

| What | Tool |
| --- | --- |
| Movement, hit and death in a live match | `tools/motion_course/live.gd` |
| Every weapon action in a live match | the same, weapons mode (`weapons.gd`) |
| Everything a live match cannot reach (swim, ladder, wall run, seats, emotes, melee variants): `-- --out <dir> [--clips a,b]`, or `--gallery` in `winpack/launch.gd` | `tools/motion_course/gallery.tscn` |

## Capture fixes not yet verified on footage

No footage was rendered with these, so the next course run has to confirm each one.

| Fix | Defect it answers |
| --- | --- |
| Side and front cameras stay out of pillars and walls, and the watching player is hidden (`shot.gd`) | run, sprint, stop, running jump and stairs side views blocked |
| Cameras hold on the body when the death clip's victim respawns (`shot.gd`) | death never seen from outside |
| Flash, incendiary and smoke are filmed last (`weapons.gd` v3) | their clouds spoil the clips after them |
