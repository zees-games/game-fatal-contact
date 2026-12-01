Real-match review: the shipped client playing a real map with bots, captured on a GPU box (staging01 or staging02) for the visual judge.

`tools/real_match_shot.sh` runs `tools/real_match.gd`: `res://game/fc.tscn` offline with `offline_bots` 4, per tier (`default` = the build's own settings, `low` = fx 0, texture 0, render scale 0.5), per mode (`ffa`, `tdm`), per map, per weapon. Frames are first person (the window itself, HUD included, no crop), behind-right and map overview, in gs-game's `_frames/<weapon>/{f,t,o}_NNN.jpg` layout, item `<map>_<mode>_<tier>`.

Every weapon prints a `REALMATCH {json}` line: held id, drawn id (`view_model.equipped()`), the drawn model's name and the HUD's weapon name. `ok` false (HUD name not starting with the drawn model's name) fails the run.

    bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/real_match_shot.sh --out screenshots/real_match --fresh all --no-report -- --modes ffa,tdm --tiers default,low --map-count 2

`tests/fixtures/owner_bootstrap/{1,2,3}.png` are the owner's bootstrap screenshots (navy dotted arms, oversized rifle, REVOLVER HUD with a rifle drawn, one hex wall texture); the judge must call all three wrong.
