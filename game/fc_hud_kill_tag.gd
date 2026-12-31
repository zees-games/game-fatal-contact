extends GSSimFcKillTag
## One "+points  Victim" line by the crosshair, in the HUD theme's look. A dark theme draws a readout: a slim plate that
## wipes in, an accent edge and tracked type, the name typing on. The bright theme ("Arcade") keeps bold outlined gold.
## The words are child Labels; the plate is drawn behind them.

const FcHudGlance := preload("fc_hud_glance.gd")
const Look := preload("fc_hud_look.gd")

## Seconds the plate takes to wipe in.
const IN_SEC := 0.16
const HEIGHT := 28.0
const PAD := 12.0
const CUT := 8.0
