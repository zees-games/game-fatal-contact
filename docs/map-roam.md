<p align="right"><a href="README.md">← Back to docs</a></p>

Map roam (`tools/map_roam.gd`, `tools/map_roam.sh`) is gs-game's shared `GSGameMapRoam` with FC's hooks; the run, the flags, the report and the verdict are documented once in gs-game's `docs/map-roam.md`.

| FC specific | What |
| --- | --- |
| `_load_map` | `FcMap.by_id` scene, `FcMapLighting`, brush collision from the pack's manifest; spawns from `map.spawns`; nav source `FcMap.nav_source` (the bots' slab filter) |
| `_mount_pack` | `FcImportedMaps.add_mounted`: `--local-packs DIR` roams every `<id>/` in a regenerated pack set before it is published |
| Default maps | `crackhouse,dm-overwatch`; the verdict's asset is `fc-dm-maps/<map>` (`tools/map_roam.conf`) |

`tools/map_roam.sh --local-packs ~/wt/fc-dm-maps-x/out` for every map of a pack set. Checking old content: point the gitignored `maps/imported_dm` link at a copy of the old pack directories; the shared packs are never touched.
