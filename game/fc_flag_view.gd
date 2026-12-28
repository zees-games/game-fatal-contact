extends Node3D

## Draws capture the flag's flags: a pole with a banner and a faint light in the team's colour, on its stand, on the floor where it was dropped, or in the carrier's hand ([code]fc_flag_carry.gd[/code]). Over each one a small see-through flag icon in the team's colour with its distance ("19.4m"), like Halo's CTF marker (`fc_ctf_indicator`, `fc_ctf_indicator_seethrough`, both on by default; no beam, no "RED FLAG" text). Built by [FcObjectives] when the game draws anything (not headless); it reads [GSObjectiveCtf] every frame, so a rebuilt layout (new map, new match) needs no wiring.

const FcGame := preload("fc_game.gd")
const FcFlagCarry := preload("fc_flag_carry.gd")
const FcLoadTimeline := preload("fc_load_timeline.gd")
const FcPaths := preload("fc_paths.gd")

const POLE_HEIGHT := 3.4
const BANNER_SIZE := Vector2(1.8, 1.2)
## The marker over the flag: icon size in texels, how big a texel is on screen (fixed size), and how see-through it is.
const ICON_PX := 64
const ICON_PIXEL := 0.0007
const ICON_ALPHA := 0.7
const DIST_FONT := 22
const DIST_PIXEL := 0.0009
const NAMES := {1: "RED", 2: "BLUE", 3: "GREEN", 4: "YELLOW"}
const COLORS := {1: Color(0.95, 0.18, 0.15), 2: Color(0.2, 0.42, 0.98), 3: Color(0.2, 0.8, 0.3), 4: Color(0.98, 0.85, 0.2)}

var game: FcGame = null
var ctf: GSObjectiveCtf = null

var _views := {}
static var _icon_texture: ImageTexture = null
## Each flag's parts looked up once at build: {team: [plate, icon, dist]}, so a frame does no node lookup.
var _parts := {}
## Formats the distance; held as a callable because it runs only when the shown tenth changes.
var _format_distance: Callable = distance_text
const NODE_NAMES := {1: &"Flag1", 2: &"Flag2", 3: &"Flag3", 4: &"Flag4"}
## gs-sim's flag markers: they place every flag each frame (null without the library: no flag is drawn).
var _markers: RefCounted = ClassDB.instantiate(&"GSSimFlagView")
## Whether a subclass draws its own marks over the flags in [method _mark].
var _own_marks := false


func _init() -> void:
	var stock := load(FcPaths.rebase(_SELF_PATH)) as Script
	_own_marks = GSNativeHooks.overridden(self, stock, PackedStringArray(["_mark"]), "flag markers")


## A flag view built once per process, hidden, so its materials, icon and label are compiled and held before a
## CTF map's first frame: built in that frame they were 143 ms of a map change's swap frame on the bench.
static var _warm: Node3D = null
## This script, for [method warm] to make one of itself.
const _SELF_PATH := "res://game/fc_flag_view.gd"
## The parts of a flag, in the order [method _build] adds them; [method warm] adds one a frame.
const _BUILD_PARTS: Array[StringName] = [&"_add_pole", &"_add_cloth", &"_add_icon", &"_add_label", &"_add_light"]


## Builds [member _warm] under [param host] (behind a loading cover) one part a frame, so no frame compiles every
## part's materials at once (all in one frame it was a 163 ms frame on the bench), each drawn far below the world,
## then hides it. A second call, or a headless process, does nothing.
static func warm(host: Node) -> void:
	if GSPlatform.is_headless() or (_warm != null and is_instance_valid(_warm)):
		return
	var view: Node3D = load(FcPaths.rebase(_SELF_PATH)).new()
	view.name = "FlagViewWarm"
	view.position = Vector3(0.0, -10000.0, 0.0)
	view.set_process(false)
	host.add_child(view)
	_warm = view
	var root: Node3D = view._add_root(1)
	for part in _BUILD_PARTS:
		await host.get_tree().process_frame
		if not is_instance_valid(view):
			return
		view.call(part, root, 1)
		FcLoadTimeline.mark("change: flag view %s" % String(part).trim_prefix("_add_"))
	await host.get_tree().process_frame
	if is_instance_valid(view):
		view.visible = false


## The colour of a team's flag.
static func name_of(team: int) -> String:
	return NAMES.get(team, "TEAM %d" % team)


static func color_of(team: int) -> Color:
	return COLORS.get(team, Color(0.8, 0.8, 0.8))


## How many flags are drawn right now.
func drawn_count() -> int:
	return _views.size()


func _process(_delta: float) -> void:
	refresh()


## Where [param team]'s flag is drawn; INF when it is not.
func view_position(team: int) -> Vector3:
	var v: Node3D = _views.get(team)
	return v.position if v != null else Vector3(INF, INF, INF)


## Brings the drawn flags in line with the mode: one per flag, placed by its state.
# native-twin: GSSimFlagView.refresh
func refresh() -> void:
	if _markers != null:
		_markers.refresh(self, get_process_delta_time(), FcFlagCarry.left_handed)


## Builds [param team]'s flag for gs-sim the first time the mode has it: [flag, plate, icon, distance].
func _add_flag(team: int) -> Array:
	_views[team] = _build(team)
	return [_views[team]] + (_parts[team] as Array)


## Frees the flag of [param team], which the mode no longer has.
func _drop_flag(team: int) -> void:
	var view: Node3D = _views.get(team)
	if is_instance_valid(view):
		view.queue_free()
	_views.erase(team)
	_parts.erase(team)


## Override to draw your own mark over [param team]'s flag; gs-sim then leaves [param _icon] and [param _dist] alone.
# hot-script: hook called once a flag each frame only when a subclass replaces it.
func _mark(_team: int, _icon: Sprite3D, _dist: Label3D) -> void:
	pass


## "19.4m": one decimal, metres (a Godot unit is a metre).
static func distance_text(metres: float) -> String:
	return "%.1fm" % maxf(metres, 0.0)


## A white flag on a pole, tinted per team by the sprite's modulate. Drawn once, shared by every marker.
static func icon_texture() -> ImageTexture:
	if _icon_texture != null:
		return _icon_texture
	var n := ICON_PX
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var pole_x := int(n * 0.2)
	var outline := Color(0.0, 0.0, 0.0, 0.55)
	# The banner: a waving cloth from the pole to the right, the top 55% of the icon.
	var top := int(n * 0.1)
	var height := int(n * 0.42)
	var right := int(n * 0.9)
	for x in range(pole_x + 2, right):
		var t := float(x - pole_x) / float(right - pole_x)
		var wave := int(round(sin(t * TAU) * n * 0.04))
		for y in range(top + wave, top + wave + height):
			var edge := x == pole_x + 2 or x == right - 1 or y == top + wave or y == top + wave + height - 1
			img.set_pixel(x, y, outline if edge else Color(1, 1, 1, 1))
	# The pole, full height, outlined so it reads on a light wall.
	for y in range(int(n * 0.04), n - 1):
		for x in range(pole_x - 2, pole_x + 3):
			var edge := x == pole_x - 2 or x == pole_x + 2
			img.set_pixel(x, y, outline if edge else Color(1, 1, 1, 1))
	_icon_texture = ImageTexture.create_from_image(img)
	return _icon_texture


## The floor under [param at], asked once each time a resting flag's point moves (a stand's own point floats a metre up).
func _grounded(at: Vector3) -> Vector3:
	if game == null or game.combat == null or game.combat.trace == null:
		return at
	var hit = game.combat.trace.ray(at + Vector3.UP * 0.6, Vector3.DOWN, 4.0)
	if hit != null and hit.ok():
		return Vector3(at.x, hit.point.y, at.z)
	return at


func _build(team: int) -> Node3D:
	var root := _add_root(team)
	_parts[team] = [null, null, null]
	for part in _BUILD_PARTS:
		call(part, root, team)
	return root


func _add_root(team: int) -> Node3D:
	var root := Node3D.new()
	root.name = NODE_NAMES.get(team, &"Flag")
	add_child(root)
	return root


func _add_pole(root: Node3D, _team: int) -> void:
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.85, 0.85, 0.88)
	var pole := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.04
	cyl.bottom_radius = 0.05
	cyl.height = POLE_HEIGHT
	pole.mesh = cyl
	pole.material_override = pole_mat
	pole.position = Vector3(0.0, POLE_HEIGHT * 0.5, 0.0)
	root.add_child(pole)


## The banner and the capture plate under the stand: one glowing, two-sided material in the team's colour.
func _add_cloth(root: Node3D, team: int) -> void:
	var colour := color_of(team)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour
	mat.emission_enabled = true
	mat.emission = colour
	mat.emission_energy_multiplier = 0.8
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var banner := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = BANNER_SIZE
	banner.mesh = quad
	banner.material_override = mat
	banner.position = Vector3(BANNER_SIZE.x * 0.5 + 0.05, POLE_HEIGHT - BANNER_SIZE.y * 0.5 - 0.1, 0.0)
	root.add_child(banner)

	var plate := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 1.4
	pm.bottom_radius = 1.4
	pm.height = 0.04
	plate.mesh = pm
	plate.material_override = mat
	plate.position = Vector3(0.0, 0.03, 0.0)
	plate.name = "Plate"
	root.add_child(plate)
	_keep_part(team, 0, plate)


## The marker over the pole and (by default) through walls: a small see-through flag icon in the team's colour.
func _add_icon(root: Node3D, team: int) -> void:
	var colour := color_of(team)
	var icon := Sprite3D.new()
	icon.name = "Icon"
	icon.texture = icon_texture()
	icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	icon.no_depth_test = true
	icon.fixed_size = true
	icon.pixel_size = ICON_PIXEL
	icon.shaded = false
	icon.double_sided = true
	icon.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	icon.modulate = Color(colour.r, colour.g, colour.b, ICON_ALPHA)
	icon.render_priority = 10
	icon.position = Vector3(0.0, POLE_HEIGHT + 0.7, 0.0)
	root.add_child(icon)
	_keep_part(team, 1, icon)


## The marker's distance, beside the icon in small text.
func _add_label(root: Node3D, team: int) -> void:
	var colour := color_of(team)
	var dist := Label3D.new()
	dist.name = "Dist"
	dist.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	dist.no_depth_test = true
	dist.fixed_size = true
	dist.pixel_size = DIST_PIXEL
	dist.font_size = DIST_FONT
	dist.outline_size = 6
	dist.outline_modulate = Color(0, 0, 0, 0.5)
	dist.modulate = Color(colour.lightened(0.45).r, colour.lightened(0.45).g, colour.lightened(0.45).b, 0.8)
	dist.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	# Beside the icon, to its right, as Halo puts it: half the icon's width plus a gap, in the label's own pixels.
	dist.offset = Vector2(ICON_PX * 0.5 * ICON_PIXEL / DIST_PIXEL + 4.0, 0.0)
	dist.render_priority = 10
	dist.position = Vector3(0.0, POLE_HEIGHT + 0.7, 0.0)
	root.add_child(dist)
	_keep_part(team, 2, dist)


## Holds a built part (0 the plate, 1 the icon, 2 the distance) for [method refresh], so it is never looked up by name.
## The warm-up builds the parts with no slot to fill, and keeps nothing.
func _keep_part(team: int, index: int, part: Node) -> void:
	var parts: Variant = _parts.get(team)
	if parts is Array:
		parts[index] = part


func _add_light(root: Node3D, team: int) -> void:
	var colour := color_of(team)
	var light := OmniLight3D.new()
	light.light_color = colour
	light.omni_range = 5.0
	light.light_energy = 0.8
	light.position = Vector3(0.0, 1.5, 0.0)
	root.add_child(light)
