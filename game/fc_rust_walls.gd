extends RefCounted
## What gs-sim needs to find the wall in front of a barrel itself, inside its weapon turns, instead of asking
## [code]fc_rust_weapons.gd[/code]'s Callable for every player who may fire. Off with [member AwWallSlam.native_probe],
## with an older gs-sim, and for a rig whose script has its own [code]wall_barrel[/code]: those are asked as before.

const HOOKS_PATH := "res://addons/gs_core/core/gs_native_hooks.gd"
const RIG_PATH := "res://addons/fc_weapons/runtime/aw_weapon_rig_aim.gd"
const HOOKS: PackedStringArray = ["wall_barrel"]

var _world: Object = null
var _hooks: GDScript = null
var _rig_base: GDScript = null
## What the world was last told: the physics world (null for "ask the Callable") and the open-air sphere.
var _space: World3D = null
var _bound := false


## [param world] takes the hands, or this does nothing.
func open(world: Object) -> void:
	_world = null
	if not world.has_method(&"set_wall_hands") or not ResourceLoader.exists(HOOKS_PATH) or not ResourceLoader.exists(RIG_PATH):
		return
	_world = world
	_hooks = load(HOOKS_PATH)
	_rig_base = load(RIG_PATH)
	_space = null
	_bound = AwWallSlam.bound_first
	_world.call(&"set_wall_rules", _space, _bound)  # perf-lint: allow dynamic_call once a match; gs-sim is reached by name


## Before the turns: where walls are looked for, sent when it or a switch changed.
func prepare(p: Node3D) -> void:
	if _world == null:
		return
	var space: World3D = p.get_world_3d() if AwWallSlam.native_probe and p.is_inside_tree() else null
	if space == _space and AwWallSlam.bound_first == _bound:
		return
	_space = space
	_bound = AwWallSlam.bound_first
	_world.call(&"set_wall_rules", _space, _bound)  # perf-lint: allow dynamic_call when a rule changed; gs-sim is reached by name


## The gun's numbers for a definition row, empty where gs-sim takes none (it refuses a key it does not know).
func row(ads: AwAdsRules, id: StringName) -> PackedFloat64Array:
	if _world == null:
		return PackedFloat64Array()
	var w := ads.wall_for(id)
	return PackedFloat64Array([ads.view_scale_for(id), w["reach"], w["margin"], w["max"], w["floor_look"], w["cast"],
		w["spread"], w["impulse"], w["lean"]])


## A seated player's body, layers and the muzzle of each gun carried, when its arsenal goes over. [param index_by_def]
## is the exporter's numbering.
func send(id: int, rig: AwWeaponRig, arsenal: GSWeaponArsenal, index_by_def: Dictionary[GSWeaponDef, int]) -> void:
	if _world == null:
		return
	var muzzles := PackedFloat64Array()
	# FC's player is a plain Node3D, so there is often no body to pass through: the rig's own look excludes none then either.
	var body := rig._player as CollisionObject3D
	if rig._player is Node3D and rig._fx == null and not _hooks.overridden(rig, _rig_base, HOOKS, "gun barrel at a wall"):  # perf-lint: allow dynamic_call only when a script wrote to an arsenal
		var arts := AwWeaponArtTable.table()
		for number: int in arsenal._slots:
			var slot: GSWeaponSlot = arsenal._slots[number]
			var art: AwWeaponVisual = arts.get(slot.def.id, null) if slot.def != null else null
			if art == null or not index_by_def.has(slot.def):
				continue
			var at := art.hip_muzzle(arsenal.fitting_at(number))
			muzzles.append_array([index_by_def[slot.def], at.x, at.y, at.z])
	_world.call(&"set_wall_hands", id, body.get_rid() if body != null else RID(), rig.wall_shot_mask | rig.wall_extra_mask, muzzles)  # perf-lint: allow dynamic_call as above
