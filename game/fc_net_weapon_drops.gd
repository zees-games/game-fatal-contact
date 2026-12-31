extends "fc_net_panes.gd"
## The pickup and dropped-weapon events between server and clients: follows each layer, sends, and mirrors.

const FcContent := preload("fc_content.gd")
const FcWeaponDropEvents := preload("fc_weapon_drop_events.gd")

## The drops layer this bridge last connected to. See [method _watch_drops].
var _watched_drops: Node = null

## The dropped-weapon layer this bridge last connected to.
var _watched_weapon_drops: GSWeaponDrops = null
