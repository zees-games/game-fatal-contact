<p align="right"><a href="README.md">← Back to docs</a></p>

Audio in Fatal Contact: what plays, where it comes from, and the automatic gates every shipped sound must pass.

## Rules

Every sound in `assets/audio`, except the hurt voices below, is generated: hit sounds by `tools/make_ui_audio.py` (synthesis), spoken lines by `tools/make_announcer.py` (Kokoro-82M `am_michael`, Apache 2.0 weights; see `licence.json`), grenade knocks, rolling, spoon, ear ring and fire by `tools/make_grenade_sounds.py` (synthesis). Nothing is copied or derived from the unlicensed Quake sound packs. Any other sound added later must be generated or verified CC0, with provenance in `licence.json`.

## Gates (`tools/audio_check.py`)

`python3 tools/audio_check.py [--spec DIR] [paths]` exits 1 on any failure. It checks per category: integrated LUFS range, true peak below -1 dBFS, no clipped samples, at most 10 ms of leading silence, spectral centroid ceiling, tonal-peak ratio ceiling (no pure ringing tones), and tail length. `--spec DIR` renders spectrogram PNGs to inspect.

| Category | Examples | LUFS | Centroid max | Tail max |
|---|---|---|---|---|
| hit | hit_body, hit_head, hit_armor, hit_kill | -26..-16 | low-mid | 0.4 s |
| announcer | the 31 spoken lines | -24..-12 | 2.2 kHz | 2.5 s |
| move, impact, ui, pickup, ambience | later slices | defined in the script | | |

## Measured before and after

| Sound | Before (old stock) | After (generated) |
|---|---|---|
| hit tick | centroid 6.2-7.8 kHz, true peak +0.2 to +0.9 dBFS | centroid 236-1494 Hz, true peak -2.8 to -3.2, LUFS -17.4 to -20.4, tonal 0.07-0.21 |
| kill confirm | -11 to -12 LUFS, tonal 0.43-0.72 (ringing ding), true peak -0.9 | low thud, tail 0.13-0.35 s |
| announcer | 15 of 15 fail: true peak +1.5 to +2.6, 13-45 clipped samples, 25-28 ms head silence, centroid about 3.3 kHz | 30 of 30 spoken lines pass: LUFS -13.5 to -14.5, true peak -1.7 to -2.9, 1.5-2.3 s with the reverb tail, centroid 0.9-2.2 kHz |

## Announcer

`game/fc_announcer.gd` queues lines: highest priority first, one at a time with a gap after each, lines older than the stale time are dropped. Settings (0 = off, no caps): `announce_<line>` is the streak or multi-kill count that triggers the line, `announce_gap` and `announce_stale` are seconds.

## Audit of every sound (status)

Status "done" means replaced and gated; "pending" means still the old stock or recorded file, owned by a later slice.

| Event | Current file | Problem | Replacement | Status |
|---|---|---|---|---|
| hit marker, headshot, armour, kill confirm | assets/audio hit_* | old tick was a bright ding | generated low thuds | done |
| announcer and streak lines | assets/audio announcer | old lines clipped | Kokoro `am_michael` plus effects | done |
| medals revenge, shutdown, point blank, no scope, long shot, nemesis | stock announcer/* | clipping, bright | spoken `am_michael` lines, queued by `FcAnnouncer` | done |
| flag taken, lost, captured; point captured, lost | stock announcer/* | clipping, bright | spoken `am_michael` lines | done |
| flag dropped (not by you), returned | stock interface/* | plain cues | unchanged | open |
| vote start, end, warning, count | stock interface/* | blips and dings | generated | pending |
| spawn, hurt, death | stock interface/phase_jump, body/punch* | not measured | generated | pending |
| footsteps per surface, jump, land, slide, wall run, dash | stock footsteps/*, landing/* | not measured | generated | pending |
| impacts, ricochets, explosions | weapons pack impact, explosion | owned by the weapons pack | weapons pack | pending |
| pickups | weapons equip | not measured | generated | pending |
| beacon | toys bell | ringing bell | generated | pending |
| ambience, music stingers | per map | not audited | generated | pending |
| weapon fire, reload, bolt | fc-weapons | owned by fc-weapons | fc-weapons | pending |

## Hurt voices and screen blood

A player who is hurt grunts in the voice of the body they are drawn with, and the edge of their view is spattered with a little blood. The recordings in `assets/audio/hurt` are CC0 (`licence.json`), built by `tools/make_hurt_voices.py`. The server sets all of it; clients follow. A player with gore off sees no blood.

| Cvar | Default | What it does |
|---|---|---|
| `fc_hurt_voice` | 1 | Hurt grunts |
| `fc_hurt_voice_others` | 1 | Hear other players' grunts |
| `fc_hurt_voice_volume` | 1.0 | Loudness |
| `fc_hurt_voice_pitch` | 1.0 | Pitch |
| `fc_hurt_voice_cooldown_ms` | 700 | Least time between one player's grunts |
| `fc_hurt_voice_min_damage` | 5 | Damage below this is silent |
| `fc_hurt_voice_range` | 28 | Metres others are heard from; 0 leaves it to the sound's own reach |
| `fc_hurt_voice_default` | man | Voice of a body not in the map: `man`, `gruff`, `light` or `none` |
| `fc_hurt_voice_map` | see `fc_hurt_rules.gd` | `body=voice` list |
| `fc_blood_screen` | 1 | Blood at the edge of the view |
| `fc_blood_screen_opacity` | 0.55 | How solid it is |
| `fc_blood_screen_health` | 0.6 | Health fraction below which some blood stays; 0 is never |
| `fc_blood_screen_hit` | 0.5 | Spatter from a 50 damage hit |
| `fc_blood_screen_fade_sec` | 2.5 | Time for a hit's spatter to fade |

A hit also knocks the gun in your hands, away from the shot, and it sways back. Only the view model moves; aim and bullets do not. 0 or -1 in any of the first three switches it off.

| Cvar | Default | What it does |
|---|---|---|
| `fc_hurt_sway` | 1.0 | Strength, a multiplier |
| `fc_hurt_sway_degrees` | 2.5 | Turn from a 40 damage hit |
| `fc_hurt_sway_sec` | 0.7 | Time to settle |
| `fc_hurt_sway_aimed` | 0.35 | Share left while aiming (none through a scope) |

