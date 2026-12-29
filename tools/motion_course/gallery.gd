extends Node
## The part of the motion course the live match cannot reach: one match avatar on a gridded floor, driven through the
## figure's and the weapon model's own hooks (what fc_player_figure.gd calls), filmed from four cameras. No server, no
## map. For looking at; the only numbers are the `gun:` lines of the pitch clips (where the muzzle points).
## Run on a GPU: godot --path . res://tools/motion_course/gallery.tscn -- --out <dir> [--clips a,b] [--offscreen 1]
##   [--body fc_swat] (a registered match body from assets/team_bodies instead of the stock person) [--person 1] (which stock person)
##   [--style heavy:support=-0.2,-0.1,-0.2] (a carry style's value for this run, to try one before it is written; may repeat)
## Headless it films nothing and only drives the clips.
## Writes <out>/_frames/<clip>/*.jpg + frames.txt (winpack/encode.sh makes clips of them) and <out>/sheets/<clip>.jpg
## (12 frames of the clip, two to a row). Views left to right: front, right side, behind right, close front left.

const DT := 1.0 / 60.0
## Every this many simulated frames one is kept.
const KEEP := 3
const VIEW := Vector2i(480, 540)
const SHEET_FRAMES := 12
const WARM := 90

var _out := ""
var _only: PackedStringArray = []
var _offscreen := false
var _body := ""
var _person := 1
var _style_sets: PackedStringArray = []
var _t: Object
var _figure_script: GDScript
var _views: Array[SubViewport] = []
var _cameras: Array[Camera3D] = []
var _figure: Node3D
var _model: Node3D
var _weapon: StringName = &""
var _wall: MeshInstance3D
var _ladder: Node3D
var _seat: MeshInstance3D
var _yard: Node3D
var _pos := Vector3.ZERO
var _was: Dictionary = {}


func _ready() -> void:
	get_tree().create_timer(1500.0).timeout.connect(func() -> void: get_tree().quit(2))
	var args := OS.get_cmdline_user_args()
	for i: int in range(0, args.size() - 1):
		match args[i]:
			"--out": _out = args[i + 1]
			"--clips": _only = args[i + 1].split(",", false)
			"--body": _body = args[i + 1]
			"--person": _person = int(args[i + 1])
			"--style": _style_sets.append(args[i + 1])
			"--offscreen": _offscreen = args[i + 1] == "1"
	if _out == "":
		printerr("gallery: --out <dir> is required")
		get_tree().quit(1)
		return
	_t = (load("res://game/fc_player_tunables.gd") as GDScript).call(&"make")
	_figure_script = load("res://game/fc_player_figure.gd")
	_build_stage()
	if _offscreen:
		RenderingServer.render_loop_enabled = false
	await _run()
	get_tree().quit(0)


# --- The clips --------------------------------------------------------------

## [name, seconds, weapon ("" is empty hands)]
func _clips() -> Array:
	# Without this the art table is empty and every clip is filmed with no gun.
	(load("res://game/fc_weapon_roles.gd") as GDScript).call(&"ensure")
	var clips: Array = [["idle_rifle", 3.0, &"rifle"], ["aim_pitch_rifle", 4.0, &"rifle"], ["aim_down_sights", 3.0, &"rifle"],
		["fire_rifle", 2.0, &"rifle"], ["fire_pistol", 2.0, &"pistol"], ["fire_shotgun", 2.0, &"shotgun"]]
	for id: StringName in [&"rifle", &"smg", &"lmg", &"pistol", &"shotgun", &"sniper", &"minigun", &"launcher", &"beamer"]:
		clips.append(["hold_walk_" + id, 2.0, id])
		clips.append(["hold_run_" + id, 2.0, id])
		clips.append(["reload_" + id, 4.0, id])
		clips.append(["ads_" + id, 2.4, id])
		clips.append(["crouch_ads_" + id, 2.4, id])
		clips.append(["move_fire_" + id, 4.0, id])
		for way: String in ["pitch_", "pitch_run_", "pitch_ads_", "pitch_ads_run_"]:
			clips.append([way + id, 4.0, id])
	clips.append_array([["ads_charge_rifle", 2.4, &"charge_rifle"], ["hold_run_charge_rifle", 2.0, &"charge_rifle"]])
	clips.append_array([["switch_rifle_pistol", 3.0, &"rifle"], ["knife_slash", 2.5, &"knife"], ["knife_stab", 2.5, &"knife"],
		["punch", 2.5, &""], ["grenade_throw", 3.0, &"frag"], ["knife_windup_throw", 3.0, &"knife"], ["flinch", 2.0, &"rifle"],
		["bash_pistol", 2.5, &"pistol"], ["bash_smg", 2.5, &"smg"], ["bash_sniper", 2.5, &"sniper"], ["bash_minigun", 2.5, &"minigun"],
		["slide", 2.5, &"rifle"], ["crouch_reload", 4.0, &"rifle"], ["swim", 4.0, &"rifle"], ["climb", 4.0, &"rifle"],
		["wall_run_left", 2.5, &"rifle"], ["wall_run_right", 2.5, &"rifle"], ["wall_jump", 2.5, &"rifle"], ["dash", 2.0, &"rifle"],
		["launch", 2.5, &"rifle"], ["seated", 3.0, &""], ["driving", 3.0, &""]])
	for id: StringName in [&"wave", &"nod", &"shake_head", &"point", &"thumbs_up", &"shrug", &"cheer", &"dance", &"clap", &"bow",
			&"salute", &"arms_crossed", &"hands_on_hips", &"sit"]:
		clips.append(["emote_" + id, 4.0, &"rifle"])
	# Standing still and hit, in every hold: long enough for a weight shift each way, hits apart and in a row.
	for hold: Array in [["rifle", &"rifle"], ["pistol", &"pistol"], ["knife", &"knife"], ["bare", &""]]:
		for stance: String in ["", "crouch_"]:
			clips.append([stance + "stand_" + hold[0], 12.0, hold[1]])
			clips.append([stance + "hit_" + hold[0], 5.0, hold[1]])
	clips.append_array([["death", 3.0, &"rifle"], ["gib_limbs", 3.0, &"rifle"], ["gib_explode", 3.0, &"rifle"]])
	return clips


## The controls of the per-weapon clips: a run held, a reload, and aimed level then up and down the pitch range, standing or crouched.
func _weapon_controls(name: String, t: float) -> Dictionary:
	if name.contains("stand_") or name.contains("hit_"):
		return _still_controls(name, t)
	if name.begins_with("hold_walk_"):
		return {"velocity": Vector3(0.0, 0.0, -float(_t.get(&"max_speed")) * float(_t.get(&"walk_speed_scale")))} if t >= 0.6 else {}
	if name.begins_with("hold_run_"):
		return {"velocity": Vector3(0.0, 0.0, -float(_t.get(&"max_speed")))} if t >= 0.6 else {}
	if name.begins_with("move_fire_"):
		return _move_fire_controls(t)
	if name.begins_with("pitch_"):
		return _pitch_controls(name, t)
	if name.begins_with("reload_"):
		return {"reload": t >= 0.4 and t < 3.4}
	return {"crouched": name.begins_with("crouch_"), "ads": t >= 0.2,
		"aim": 0.7 if t >= 1.2 and t < 1.8 else (-0.7 if t >= 1.8 else 0.0)}


## A second each of: crouched still and firing, crouch-running firing, running firing, then running and firing aimed up.
func _move_fire_controls(t: float) -> Dictionary:
	var crouched := t < 2.0
	var speed := float(_t.get(&"max_speed")) * (0.5 if crouched else 1.0)
	return {"crouched": crouched, "velocity": Vector3(0.0, 0.0, -speed) if t >= 1.0 else Vector3.ZERO,
		"aim": 0.7 if t >= 3.0 else 0.0, "do_fire": t >= 0.3 and int(t / DT) % 12 == 0}


## Level, 1.2 rad up held 1.3 s, then 1.2 rad down held: what is lost while the look is held shows as drift.
func _pitch_controls(name: String, t: float) -> Dictionary:
	var speed := float(_t.get(&"max_speed")) if name.contains("_run_") else 0.0
	return {"ads": name.contains("_ads_"), "velocity": Vector3(0.0, 0.0, -speed),
		"aim": 0.0 if t < 0.7 else (1.2 if t < 2.3 else -1.2)}


## Standing still, and hit at 0.4 s and then three times in a row.
func _still_controls(name: String, t: float) -> Dictionary:
	var hit := false
	for at: float in [0.4, 2.0, 2.3, 2.6]:
		hit = hit or (t >= at and t < at + 0.1)
	return {"crouched": name.begins_with("crouch_"), "do_flinch": hit and name.contains("hit_")}


## The controls of clip [param name] at [param t] seconds. Keys starting "do_" happen on the frame they turn true.
func _controls(name: String, t: float) -> Dictionary:
	var c: Dictionary = {}
	var run: float = _t.get(&"max_speed")
	for prefix: String in ["hold_walk_", "hold_run_", "reload_", "ads_", "crouch_ads_", "move_fire_", "pitch_",
			"stand_", "crouch_stand_", "hit_", "crouch_hit_"]:
		if name.begins_with(prefix):
			return _weapon_controls(name, t)
	if name.begins_with("emote_"):
		c.do_emote = t >= 0.4
		return c
	if name.begins_with("bash_"):
		return {"do_bash": (t >= 0.5 and t < 0.6) or (t >= 1.5 and t < 1.6)}
	match name:
		"aim_pitch_rifle":
			c.aim = sin(clampf((t - 0.3) / 3.4, 0.0, 1.0) * TAU) * 1.2
		"aim_down_sights":
			c.ads = t >= 0.5 and t < 2.2
		"fire_rifle":
			c.do_fire = t >= 0.4 and t < 1.6 and int(t / DT) % 6 == 0
		"fire_pistol", "fire_shotgun":
			c.do_fire = t >= 0.4 and t < 1.6 and int(t / DT) % 36 == 0
		"switch_rifle_pistol":
			c.switching = (t >= 0.5 and t < 0.9) or (t >= 1.9 and t < 2.3)
			c.equip = &"pistol" if t >= 0.7 and t < 2.1 else &"rifle"
		"knife_slash":
			c.do_swing = (t >= 0.4 and t < 0.5) or (t >= 1.4 and t < 1.5)
		"knife_stab":
			c.do_stab = (t >= 0.4 and t < 0.5) or (t >= 1.4 and t < 1.5)
		"punch":
			c.do_swing = (t >= 0.4 and t < 0.5) or (t >= 1.4 and t < 1.5)
		"grenade_throw", "knife_windup_throw":
			c.charge = clampf((t - 0.4) / 1.0, 0.0, 1.0) if t >= 0.4 and t < 1.8 else -1.0
			c.do_throw = t >= 1.8
		"flinch":
			c.do_flinch = (t >= 0.4 and t < 0.5) or (t >= 1.3 and t < 1.4)
		"slide":
			if t < 1.8:
				c.velocity = Vector3(0.0, 0.0, -run * clampf(1.4 - maxf(t - 0.5, 0.0) * 0.6, 0.5, 1.4))
			c.sliding = t >= 0.6 and t < 1.8
			c.crouched = c.sliding
		"crouch_reload":
			c.crouched = t >= 0.3
			c.reload = t >= 0.8 and t < 3.6
		"swim":
			c.swimming = true
			c.floor = false
			if t >= 1.5:
				c.velocity = Vector3(0.0, 0.0, -2.5)
		"climb":
			c.climbing = true
			c.floor = false
			c.velocity = Vector3(0.0, 1.6 if t >= 0.8 and t < 2.4 else (-1.6 if t >= 3.0 else 0.0), 0.0)
		"wall_run_left", "wall_run_right":
			c.velocity = Vector3(0.0, 0.0, -run)
			c.floor = false
			c.wall_run = -1.0 if name == "wall_run_left" else 1.0
		"wall_jump":
			c.floor = t < 0.5 or t >= 1.4
			c.velocity = Vector3(0.0, 0.0, -run)
			if not c.floor:
				c.wall_run = 1.0 if t < 0.9 else 0.0
				c.velocity = Vector3(-4.0 if t >= 0.9 else 0.0, 5.0 - 20.0 * (t - 0.9) if t >= 0.9 else 0.0, -run)
			c.do_move = &"wall_jump" if t >= 0.9 else &""
		"dash":
			c.velocity = Vector3(0.0, 0.0, -12.0 if t >= 0.5 and t < 0.75 else (-run if t < 1.5 else 0.0))
			c.do_move = &"dash" if t >= 0.5 else &""
		"launch":
			var air := t - 0.5
			c.floor = air < 0.0 or air > 0.9
			if not c.floor:
				c.velocity = Vector3(0.0, 9.0 - 20.0 * air, -3.0)
			c.do_move = &"launch" if t >= 0.5 else &""
		"seated":
			c.seated = true
		"driving":
			c.seated = true
			c.driving = true
		"death", "gib_limbs", "gib_explode":
			c.alive = t < 0.5
	return c


# --- One frame --------------------------------------------------------------

func _step(name: String, t: float) -> void:
	var c := _controls(name, t)
	if c.has("equip") and c.equip != _weapon:
		_equip(c.equip)
	var velocity: Vector3 = c.get("velocity", Vector3.ZERO)
	_pos += velocity * DT
	var on_floor: bool = c.get("floor", true)
	if on_floor:
		_pos.y = 0.0
	_figure.position = _pos
	if name == "death" and t >= 0.5 and _yard == null:
		_fall(velocity)
	elif name.begins_with("gib_") and t >= 0.5 and _yard == null:
		_break(name == "gib_explode", velocity)
	var side: float = c.get("wall_run", 0.0)
	_wall.visible = side != 0.0
	var plane := Plane()
	if side != 0.0:
		var point := Vector3(side * 0.45, 0.0, _pos.z)
		plane = Plane(Vector3(-side, 0.0, 0.0), point)
		_wall.position = point + Vector3(side * 0.1, 1.5, 0.0)
	_ladder.visible = name == "climb"
	_seat.visible = name == "seated" or name == "driving"
	var crouched: bool = c.get("crouched", false)
	_figure.call(&"set_motion", {"on_floor": on_floor, "vertical": velocity.y, "crouched": crouched,
		"crouch": 1.0 if crouched else 0.0, "sliding": c.get("sliding", false), "swimming": c.get("swimming", false),
		"climbing": c.get("climbing", false), "alive": c.get("alive", true), "wall_running": side != 0.0,
		"velocity": velocity, "wall": plane, "aim": c.get("aim", 0.0), "sprinting": false,
		"seated": c.get("seated", false), "driving": c.get("driving", false)})
	var hold := 0
	if _weapon != &"":
		hold = 2 if _weapon == &"knife" or _weapon == &"frag" else 1
	_figure.call(&"set_hold", hold)
	_figure.call(&"set_throw_charge", c.get("charge", -1.0))
	if _model != null and _weapon != &"":
		for hook: Array in [[&"reload", &"on_reloading"], [&"switching", &"on_switching"], [&"ads", &"on_aiming"]]:
			var on: bool = c.get(String(hook[0]), false)
			if on != _was.get(String(hook[0]), false):
				_model.call(hook[1], on)
		if c.has("charge"):
			_model.call(&"on_charge", maxf(c.charge, 0.0))
	if _pressed(c, "do_fire"):
		_model.call(&"on_fired", Vector2(0.5, 0.1))
	if _pressed(c, "do_swing"):
		_figure.call(&"swing")
		if _weapon != &"":
			_model.call(&"swing")
	if _pressed(c, "do_bash"):
		_figure.call(&"bash")
		_model.call(&"on_fired", Vector2(0.5, 0.1), 2)  # AwWeaponNet.KIND_SWING, the path a watcher takes
	if _pressed(c, "do_stab"):
		_figure.call(&"swing", &"stab")
		_model.call(&"swing")
	if _pressed(c, "do_throw"):
		_figure.set(&"throws_blade", _weapon == &"knife")  # as the game does: a frag is lobbed, not flicked
		_figure.call(&"throw_release")
		_model.call(&"throw")
	if _pressed(c, "do_flinch"):
		_figure.call(&"flinch")
	if c.get("do_move", &"") != &"" and _was.get("do_move", &"") == &"":
		_figure.call(&"play_move", c.do_move)
	if _pressed(c, "do_emote"):
		_emote(name.trim_prefix("emote_"))
	_was = c
	_figure.call(&"animate", Vector2(velocity.x, velocity.z).length(), DT)
	_place_cameras(name)


func _pressed(c: Dictionary, key: String) -> bool:
	return c.get(key, false) and not _was.get(key, false)


func _emote(id: String) -> void:
	if id == "shake_head":
		_figure.call(&"emote", (load("res://addons/gs_player_char/core/gs_humanoid_clips.gd") as GDScript).get_script_constant_map()[&"NO"])
	elif not _figure.call(&"play_action", StringName(id), id == "dance" or id == "clap" or id == "sit", 0.0):
		printerr("gallery: no clip for emote " + id)


# --- The stage --------------------------------------------------------------

func _equip(id: StringName) -> void:
	_weapon = id
	if _model == null:
		return
	if id == &"":
		_model.call(&"clear")
		return
	var table: GDScript = load("res://addons/fc_weapons/art/aw_weapon_art_table.gd")
	var art: Object = table.call(&"get_art", id)
	if art == null:
		printerr("gallery: no art for " + String(id))
	_model.call(&"equip", art)
	var carry: Object = _figure.get(&"carry")
	if id != &"knife" and id != &"frag":
		carry.call(&"set_class", _figure_script.call(&"_carry_class", id))
		carry.set(&"weight", 1.0)


## `--style kind:property=value` put on every body's style of that kind (three numbers are a vector).
func _set_styles() -> void:
	for text in _style_sets:
		var kind := text.get_slice(":", 0)
		var property := text.get_slice(":", 1).get_slice("=", 0)
		var numbers := text.get_slice("=", 1).split_floats(",")
		var value: Variant = Vector3(numbers[0], numbers[1], numbers[2]) if numbers.size() == 3 else numbers[0]
		for set_name: StringName in [&"_carry_styles", &"_build_carry_styles_tall", &"_carry_styles_high"]:
			var style: Resource = _figure_script.call(set_name).get(StringName(kind))
			if style == null or not property in style:
				printerr("gallery: no style value: ", text)
				continue
			style.set(property, value)


func _spawn(weapon: StringName) -> void:
	if _figure != null:
		_figure.queue_free()
	_was = {}
	_pos = Vector3.ZERO
	if _yard != null:
		_yard.queue_free()
		_yard = null
	_figure = (load("res://addons/gs_player_char/nodes/gs_humanoid_figure.gd") as GDScript).new()
	add_child(_figure)
	var height: float = _t.get(&"stand_height")
	_figure.set(&"own_look_down_back", 0.0)
	_figure.set(&"floor_reach", 0.6)
	var max_speed: float = _t.get(&"max_speed")
	var mid: float = max_speed * (1.0 + float(_t.get(&"walk_speed_scale"))) * 0.5
	_figure.call(&"set_run_speeds", mid, mid - 0.3)
	_figure.set(&"sprint_speed", 4.8)
	_figure.set(&"run_clip_max_speed", 8.0)
	var gait: Dictionary = (load("res://game/fc_player_tunables.gd") as GDScript).get_script_constant_map()["GAIT"]
	for key: StringName in gait:
		_figure.set(key, gait[key])
	var bodies: GDScript = load("res://game/fc_team_bodies.gd")
	var look: Object = bodies.call(&"look_of", null, StringName("arena-player-%08d" % _person), 1, _person)
	if _body != "":
		var got: Array = bodies.call(&"register", _body, "res://assets/team_bodies")
		if got.is_empty() or got[0] == &"":
			printerr("gallery: body not found: ", _body)
		else:
			look.set(&"body", StringName(_body))
	(load("res://game/fc_body_fingers.gd") as GDScript).call(&"mend", look.get(&"body"))
	_set_styles()
	_figure.call(&"build", look, height)
	# The same body stands and breathes alike in every run, so two builds can be compared frame by frame.
	(_figure.get(&"secondary") as Object).set(&"variation_seed", 1 + _person)
	var carry: Object = _figure.get(&"carry")
	var high: bool = _figure_script.call(&"_head_high", _figure, height)
	carry.set(&"class_styles", _figure_script.call(&"_carry_styles_high" if high else &"_carry_styles"))
	_figure.set(&"at_eye", true)
	_model = (load("res://addons/fc_weapons/view/aw_world_model.gd") as GDScript).new()
	_model.set(&"hide_while_switching", false)
	_model.set(&"effects", false)
	add_child(_model)
	if not _model.call(&"attach_to", _figure):
		printerr("gallery: the weapon did not attach")
	_equip(weapon)


## A death as the game plays it (FcPlayerBody.fall_body): the gun is dropped and a ragdoll takes the body's place.
## The figure's own dead pose (alive false) is only what shows where ragdolls are off.
func _fall(velocity: Vector3) -> void:
	_yard = (load("res://addons/gs_player_char/nodes/gs_player_ragdolls.gd") as GDScript).new()
	add_child(_yard)
	var death: Object = (load("res://addons/gs_player_char/core/gs_player_death.gd") as GDScript).new()
	death.set(&"reaction", &"crumple")
	death.set(&"roll_seed", 99)
	death.set(&"direction", Vector3(0.0, 0.0, 1.0))
	death.set(&"damage", 60.0)
	if _model != null and _weapon != &"":
		_yard.call(&"drop_prop", _model, velocity)
		_model.visible = false
	if _yard.call(&"spawn", _figure, death, velocity) != null:
		_figure.visible = false


## A kill that takes the body apart, as FcPlayerBody.break_body then fall_body draw it: the head and left arm
## off (parts 3), or the whole body burst. What is left of the body falls as a ragdoll.
func _break(explode: bool, velocity: Vector3) -> void:
	var rules: Object = (load("res://addons/gs_player_char/core/gs_player_break_rules.gd") as GDScript).new()
	rules.set(&"mode", 2 if explode else 1)
	rules.set(&"limbs", 2)
	rules.set(&"criticals_only", false)
	rules.set(&"min_power", 0.0)
	_yard = (load("res://addons/gs_player_char/nodes/gs_player_ragdolls.gd") as GDScript).new()
	add_child(_yard)
	if _model != null and _weapon != &"":
		_yard.call(&"drop_prop", _model, velocity)
		_model.visible = false
	var broke: GDScript = load("res://addons/gs_player_char/nodes/gs_player_body_break.gd")
	broke.call(&"break_apart", _figure, _yard, rules, _figure.global_position, Vector3(0.0, 0.0, 1.0), 99, true, true,
			-1 if explode else 3)
	var death: Object = (load("res://addons/gs_player_char/core/gs_player_death.gd") as GDScript).new()
	death.set(&"reaction", &"crumple")
	death.set(&"roll_seed", 99)
	death.set(&"direction", Vector3(0.0, 0.0, 1.0))
	if _figure.visible and _yard.call(&"spawn", _figure, death, velocity) != null:
		_figure.visible = false


func _build_stage() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.35, 0.42, 0.5)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.8, 0.82, 0.86)
	environment.ambient_light_energy = 0.6
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)
	# Half-metre squares, fixed to the world, so a sliding foot shows.
	var grid := Image.create(128, 128, true, Image.FORMAT_RGB8)
	grid.fill(Color(0.5, 0.5, 0.5))
	grid.fill_rect(Rect2i(0, 0, 64, 64), Color(0.36, 0.36, 0.36))
	grid.fill_rect(Rect2i(64, 64, 64, 64), Color(0.36, 0.36, 0.36))
	grid.generate_mipmaps()
	var paint := StandardMaterial3D.new()
	paint.albedo_texture = ImageTexture.create_from_image(grid)
	paint.uv1_scale = Vector3(100.0, 100.0, 1.0)
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(100.0, 100.0)
	floor_mesh.material = paint
	var ground := MeshInstance3D.new()
	ground.mesh = floor_mesh
	add_child(ground)
	var solid := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = WorldBoundaryShape3D.new()
	solid.add_child(shape)
	add_child(solid)
	var brick := BoxMesh.new()
	brick.size = Vector3(0.2, 3.0, 80.0)
	var brick_paint := StandardMaterial3D.new()
	brick_paint.albedo_color = Color(0.55, 0.32, 0.24, 0.45)
	brick_paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	brick.material = brick_paint
	_wall = MeshInstance3D.new()
	_wall.mesh = brick
	add_child(_wall)
	_ladder = Node3D.new()
	add_child(_ladder)
	for i: int in 24:
		var rung := MeshInstance3D.new()
		var bar := BoxMesh.new()
		bar.size = Vector3(0.6, 0.04, 0.04)
		rung.mesh = bar
		rung.position = Vector3(0.0, i * 0.3, -0.4)
		_ladder.add_child(rung)
	# What a seated body sits on: without it a chair sit reads as a squat.
	var seat := BoxMesh.new()
	seat.size = Vector3(0.5, 0.18, 0.3)
	seat.material = brick_paint
	_seat = MeshInstance3D.new()
	_seat.mesh = seat
	_seat.position = Vector3(0.0, 0.09, 0.32)
	add_child(_seat)
	var watchers: Variant = (load("res://addons/gs_player_char/nodes/gs_humanoid_frames.gd") as GDScript).get(&"watchers")
	for i: int in 4:
		var view := SubViewport.new()
		view.size = VIEW
		view.msaa_3d = Viewport.MSAA_4X
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		view.world_3d = get_viewport().find_world_3d()
		add_child(view)
		var camera := Camera3D.new()
		camera.fov = 45.0
		view.add_child(camera)
		camera.current = true
		(watchers as Array).append(camera)
		_views.append(view)
		_cameras.append(camera)


func _place_cameras(name: String) -> void:
	var base := Vector3(_pos.x, _pos.y, _pos.z)
	var chest := base + Vector3.UP * 0.95
	# Behind the wall the right-hand views would see brick: the wall is see-through, so they stay.
	var places: Array[Vector3] = [Vector3(0.0, 1.3, -3.3), Vector3(3.4, 1.1, 0.0), Vector3(1.5, 2.0, 2.6), Vector3(-0.8, 1.55, -1.3)]
	for i: int in 4:
		var target := chest if i < 3 else base + Vector3.UP * (0.45 if name.begins_with("gib_") else 0.7 if name.begins_with("emote_sit") or name == "seated" else 1.25)
		_cameras[i].look_at_from_position(base + places[i], target)


# --- Recording ----------------------------------------------------------------

func _frame() -> void:
	await get_tree().process_frame
	if _offscreen:
		RenderingServer.force_draw(false, DT)


func _grab() -> Image:
	var canvas: Image = null
	for i: int in 4:
		var image := _views[i].get_texture().get_image()
		if canvas == null:
			canvas = Image.create(VIEW.x * 4, VIEW.y, false, image.get_format())
		canvas.blit_rect(image, Rect2i(Vector2i.ZERO, VIEW), Vector2i(VIEW.x * i, 0))
	return canvas


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(_out.path_join("sheets"))
	for clip: Array in _clips():
		var name: String = clip[0]
		if not _only.is_empty() and not _only.has(name):
			continue
		_spawn(clip[2])
		# Standing first, so the model is built and the pose has settled.
		var standing: Dictionary = {"swim": "swim", "climb": "climb", "seated": "seated", "driving": "driving"}
		for i: int in WARM:
			_step(standing.get(name, "warm"), 0.0)
			await _frame()
		var folder := _out.path_join("_frames").path_join(name)
		DirAccess.make_dir_recursive_absolute(folder)
		var list := ""
		var kept: Array[Image] = []
		var total := int(float(clip[1]) / DT)
		for i: int in total:
			_step(name, i * DT)
			await _frame()
			if i % 12 == 0 and (name.contains("ads_") or name.contains("pitch_")):
				_report_gun(name, i * DT)
			# A headless run only proves the clips drive the figure and the weapon without errors.
			if i % KEEP != 0 or DisplayServer.get_name() == "headless":
				continue
			var image := _grab()
			var file := "%04d.jpg" % (i / KEEP)
			image.save_jpg(folder.path_join(file), 0.9)
			list += "file '%s'\nduration %f\n" % [file, KEEP * DT]
			kept.append(image)
		var frames := FileAccess.open(folder.path_join("frames.txt"), FileAccess.WRITE)
		frames.store_string(list)
		frames.close()
		if not kept.is_empty():
			_sheet(name, kept)
		print("gallery: %s %d frames" % [name, kept.size()])


## Prints the gun against the look: the muzzle's pitch, and how far bore and firing hand are from eye height.
func _report_gun(name: String, t: float) -> void:
	var body: Transform3D = _figure.global_transform.affine_inverse()
	var skeleton: Skeleton3D = _figure.call(&"skeleton")
	var bones: Transform3D = body * skeleton.global_transform
	var head: Transform3D = bones * skeleton.get_bone_global_pose(skeleton.find_bone("Head"))
	var hand: Vector3 = (bones * skeleton.get_bone_global_pose(skeleton.find_bone("Middle1.R"))).origin
	var muzzle: Transform3D = body * (_model.call(&"muzzle_transform") as Transform3D)
	var along := -muzzle.basis.z.normalized()
	# Where the bore line passes nearest the head bone: what the shooter would sight along.
	var near := muzzle.origin + along * (head.origin - muzzle.origin).dot(along) - head.origin
	print("gun: %s t=%.1f look %.0f muzzle %.0f yaw %.0f | bore past head bone %s | hand %s" % [name, t, rad_to_deg(float(_was.get("aim", 0.0))),
			rad_to_deg(asin(clampf(along.y, -1.0, 1.0))), rad_to_deg(atan2(-along.x, -along.z)), near.snappedf(0.01), (hand - head.origin).snappedf(0.01)])


func _sheet(name: String, kept: Array[Image]) -> void:
	var cell := Vector2i(960, 270)
	var sheet := Image.create(cell.x * 2, cell.y * SHEET_FRAMES / 2, false, kept[0].get_format())
	for i: int in SHEET_FRAMES:
		var small: Image = kept[i * (kept.size() - 1) / (SHEET_FRAMES - 1)].duplicate()
		small.resize(cell.x, cell.y, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(small, Rect2i(Vector2i.ZERO, cell), Vector2i(cell.x * (i % 2), cell.y * (i / 2)))
	sheet.save_png(_out.path_join("sheets").path_join(name + ".png"))
	sheet.save_jpg(_out.path_join("sheets").path_join(name + ".jpg"), 0.88)
