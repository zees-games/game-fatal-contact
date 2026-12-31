extends GSSimFcKnifeWire
## The wire format of the MORE event, the last kind the 5-bit field has: a varint sub-kind, then its body.
## KNIFE is the first sub-kind; its body is gs-weapon's GSWeaponKnifeWire.

## HOMING is a guided missile's mark (its owner and the vehicle, before that shot's LAUNCH), MINE_BLOWN a tripped claymore
## (its owner and where it lay), FLARE an illumination round's burst (0 and where): fc_gadgets.gd writes and reads all three.
enum More { KNIFE, HOST, RESPAWN_WAIT, VEHICLES, WEAPON_PACKS, WEATHER, DISASTER, HOMING, MINE_BLOWN, FLARE, MAP_PROPS }

## The gs-weapon level whose knife wire carries the Boomerang's glide and turn.
const GLIDE_LEVEL := 41
