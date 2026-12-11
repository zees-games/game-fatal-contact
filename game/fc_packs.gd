extends RefCounted

## Which of the CDN packs a player can uninstall are installed: the weapons pack (fc-weapons) and the avatar pack (gamemann/fc-player-classes).
## A native build downloads both by default and the player may turn either off (the shell's Workshop pack toggle, stored in the device file) or start with [constant WEAPONS_ARG] / [constant AVATARS_ARG].
## Without the weapons pack a player spawns and walks about with empty hands and is told so; without the avatar pack nobody draws a body (the player's own and everyone else's) and the player is told so.
## Nothing here removes code: the packs' scripts stay, only their content is not used.

const FcConfig := preload("fc_config.gd")
const WEAPONS_ID := "fc-weapons"
const AVATARS_ID := "gamemann/fc-player-classes"
const WEAPONS_ARG := "--fc-no-weapons-pack"
const AVATARS_ARG := "--fc-no-avatar-pack"
## The shell's per-device pack switches (GSCloudWorkshopDevice).
const DEVICE_FILE := "user://gs_cloud/workshop/device.json"

## Suites and tools set these to play without a pack; they are in addition to the arguments and the device file.
static var force_no_weapons := false
static var force_no_avatars := false

static var _device: Variant = null


## Whether the weapons pack is in use: off when forced, asked off on the command line or turned off on this device.
static func weapons_installed() -> bool:
	return not (force_no_weapons or _arg(WEAPONS_ARG) or _device_off(WEAPONS_ID))


## Whether the avatar pack is in use (see [method weapons_installed]).
static func avatars_installed() -> bool:
	return not (force_no_avatars or _arg(AVATARS_ARG) or _device_off(AVATARS_ID))


## Forget the device file read earlier (a pack was just turned on or off).
static func reset() -> void:
	_device = null


## The notice lines for what is missing, in the config's words; empty when both packs are in use.
static func notices(config: FcConfig) -> PackedStringArray:
	var out := PackedStringArray()
	if not weapons_installed():
		out.append(config.no_weapons_notice)
	if not avatars_installed():
		out.append(config.no_avatars_notice)
	return out


static func _arg(arg: String) -> bool:
	return OS.get_cmdline_args().has(arg) or OS.get_cmdline_user_args().has(arg)


static func _device_off(id: String) -> bool:
	if _device == null:
		var dev := GSCloudWorkshopDevice.new(DEVICE_FILE)
		var _loaded := dev.load_file()
		_device = dev
	return (_device as GSCloudWorkshopDevice).is_off(id)
