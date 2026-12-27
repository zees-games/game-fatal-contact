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

Gallery sheets were judged from 8 samples per clip on the front and side views. Not looked at: the back and head-follow views of the gallery, `clean2`, `lag1`, `lag2`, the first-person and most follow views of the course, the team bodies (SWAT and military; the footage is the stock person FFA draws), and death or gibs on the gallery beyond one ragdoll fall. Of the 3090 Ti set, only the side views and the death and hit clips.

Across every row with a gun: the gun is held at face height and covers the face or passes through the head, and the trigger hand is folded at the chin. The upper body does not follow the legs. Bots also move identically to each other.

## Standing and moving

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Idle | not ready | completely static (no breathing or weight shift); deep squat; rifle at the forehead with the stock through the head | arms, body |
| Walk | not ready | legs cycle, upper body and arms frozen | arms, body, legs |
| Run | not ready | upper body frozen; planted feet slide 1.2 to 2.0 m/s (measured); hips never twist or sway | legs, body |
| Back pedal | not ready | reads as a forward run; feet slide (measured) | legs |
| Strafe left and right | not ready | upper body identical to forward; feet slide (measured) | legs, body |
| Sprint | not ready | the best pose (rifle lowered to the chest, lean), but feet slide (measured) | legs |
| Stop | not ready | upper body frozen; both feet leave the floor (measured) | legs, body |
| Turn 90 and 180 | not ready | the body turns as one rigid unit with little stepping | legs, body |
| Run with 180 turn | not ready | upper body frozen | body |
| Crouch idle and crouch walk | not ready | barely distinct from the standing idle | legs |
| Jump | not ready | tiny, upper body rigid, no arm reaction; knees snap about 110 degrees (measured) | legs, body |
| Running jump | not ready | legs split, upper body frozen; left upper arm rolls 163 to 168 degrees in one frame on landing (measured) | arms, legs |
| Land | not ready | slight dip only; both feet leave the floor afterwards (measured) | legs |
| Stairs up and down | not ready | upper body frozen; left upper arm roll and feet off the floor (measured) | arms, legs |
| Slide | not ready | readable leg pose, but the upper body keeps the standing aim; one airborne frame | legs, body |
| Wall run left and right | not ready | plain run legs, no lean to the wall, upper body aims as normal | legs, body |
| Wall jump | not ready | reads as a hop; no push-off from the wall | legs, body |
| Dash | not ready | barely distinct from a run (brief leg extension, off hand leaves the gun for a frame) | body |
| Launch | not ready | small leg dangle only | body |
| Swim | not ready | flat prone float, no stroke or kick; the rifle swings under the body from one hand | legs, arms |
| Ladder climb | not ready | aims the rifle while climbing; no hand-over-hand, small leg motion | legs, arms |
| Prone and crawl (downed) | not applicable | downed is off in Fatal Contact (`game/fc_effects.gd`) | none |

## Hits and death

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Hit reaction | not ready | not perceptible (a slight gun dip); torso and neck move 7 degrees, head 4 (measured), gone in about 20 frames | body |
| Death, live match | not ready | ragdoll works (seen on a second bot at the frame edge in `hit_follow`, 3090 Ti set: collapses at the knees, drops the gun, lies), not filmed close up: the `death` clip's cameras follow the victim to its respawn | body |
| Ragdoll (gallery) | not ready | falls and lies on its back, but the gun stays glued to the hand and the legs stay straight with no crumple; the live fall above does not show either defect | body |
| Gibs | not ready | none appeared in the live death footage; not filmed otherwise | body |

## Weapons

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Holding: rifle, smg, pistol, shotgun | not ready | gun across the face, stock through the head | arms |
| Holding: sniper | not ready | best of the holds (eye line, no clipping seen), upper body frozen when running | arms, body |
| Holding: minigun, launcher | not ready | minigun hand and stock at the mouth; launcher tube through the head | arms |
| Aim pitch up and down | not ready | head and chest rotate with the gun; down buries the head into the chest, up tilts it far back | body, arms |
| Aim down sights | not ready | hands and arms cover the face from the front | arms |
| Draw and switch | not ready | gun pops into the raised hands, no stow or draw | arms |
| Fire: rifle, pistol, shotgun | not ready | muzzle flash only, no visible recoil or body kick; shotgun changes pose once, stock through the head | arms, body |
| Reload: rifle, pistol, smg, sniper | not ready | magazine drop and insert read, but forearms cross, the head is static and the move from face to waist is abrupt | arms |
| Reload: shotgun | not ready | hand barely moves, no shell loading visible | arms |
| Reload: minigun | not ready | gun lowered to the thighs, hands static, no reload action | arms |
| Reload: launcher | not ready | little motion, tube through the forearms | arms |
| Reload: bullpup, revolver (live course) | not ready | hands return to face height mid-reload, magazine barely visible | arms |
| Reload: lmg | not ready | no motion in the first 5 s of the live clip; the rest was not viewed | arms |
| Crouched reload | not ready | magazine swap reads, arms overlap | arms |
| Gun bash (pistol, smg, sniper, minigun) | not ready | no third-person animation in the live match | arms |
| Knife slash and stab | not ready | small arm-only move from a squat, no torso; other arm splayed | arms |
| Punch | not ready | arms flap out sideways, no forward punch | arms |
| Frag throw and knife throw | not ready | wind-up reads, but the arm only drops to chest height with no torso turn; both throws look identical | arms |

## Seats and emotes

Every emote plays with the rifle still in hand, so the gun waves or passes through the body, and each one snaps back to the aim pose.

| Animation | Verdict | Defect | Lane |
| --- | --- | --- | --- |
| Vehicle passenger seat | not ready | low crouch with hands at the shins, no seated posture | legs, arms |
| Vehicle driving | not ready | stands upright with arms splayed, no hands on a wheel | legs, arms |
| Cheer (podium winner), thumbs up | not ready | raises the rifle; no thumb readable | arms, body |
| Clap (podium others) | not ready | hands together around the gun, no clap | arms |
| Salute | not ready | hands cover the face, gun through the head | arms |
| Bow | not ready | the fold reads, but the gun drags | arms, body |
| Dance | not ready | small arm pump holding the gun | arms, body |
| Sit | not ready | crouch with the gun through the legs | legs, arms |
| Wave, nod, shake head, point, shrug, arms crossed, hands on hips | not ready | unreadable; point is only the aim pose, several crouch with the gun at the floor | arms, body |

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
