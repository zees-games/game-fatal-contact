@tool
extends "fc_player_held_gate.gd"

const OwnWaist := preload("fc_own_waist.gd")
const FcPaths := preload("fc_paths.gd")
const WORLD_MODEL_SCRIPT := "res://addons/fc_weapons/view/aw_world_model.gd"
const FcFlagCarry := preload("fc_flag_carry.gd")
const FcScopePrefs := preload("fc_scope_prefs.gd")
const FcScopeBody := preload("fc_scope_body.gd")
const FcBodyGlow := preload("fc_body_glow.gd")
## How far above its origin a drawn body looks for the floor to stand on, metres ([member GSHumanoidFigure.floor_reach]).
const FIGURE_FLOOR_REACH := 0.6  # under the 0.69 m crouched hull: nothing it stands under is in reach
## The fastest this game's figures play the run clip (m/s on a 1.8 m body, see [member GSHumanoidFigure.run_clip_max_speed]).
## FC's figure is built at the hull's 1.37 m stand height, which scales the cap down to 6.1 m/s: above the plain run (5.74),
## under the sprint (7.2).
const RUN_CLIP_MAX_SPEED := 8.0
## The gs-player-char level with per-game carry styles (GSHumanoidCarryPose.class_styles) and the run clip cap.
const CARRY_STYLES_LEVEL := 68
## gs_player_char level that draws the figure at a girth.
const GIRTH_LEVEL := 92
## Client-only gs-player-char scripts, named by path so a server does not compile their closure. OWN_VIEW_* are GSHumanoidOwnView's.
const FIGURE_ARMS_SCRIPT := "res://game/fc_figure_arms.gd"
const BODY_FINGERS_SCRIPT := "res://game/fc_body_fingers.gd"
const FIGURE_SCRIPT := "res://addons/gs_player_char/nodes/gs_humanoid_figure.gd"
const BODY_BREAK_SCRIPT := "res://addons/gs_player_char/nodes/gs_player_body_break.gd"
const FIRST_PERSON_SCRIPT := "res://addons/gs_player_char/nodes/gs_player_first_person_body.gd"
const OWN_VIEW_THIRD := 0
const OWN_VIEW_LEGS := 1
const OWN_VIEW_BODY := 2
## The render layer of your own body's shadow-only copy in first person: the sun still throws it, the flashlight
## at your eye does not (it would draw your own head on the wall in front of you). Layer 20 is the view model's.
const OWN_SHADOW_LAYER := 19
## The figure [constant OWN_SHADOW_LAYER] was last given to (a new figure gets it once).
var _own_shadow_figure: Object = null

## Breaks this player's body apart on a death, [param rules] deciding how much. Client side, drawing only. [param direction]
## is the killing hit's travel; the seed is the victim and the tick, so every client breaks the same body the same way.
func break_body(
	rules: GSPlayerBreakRules, direction: Vector3, p_seed: int, critical: bool
) -> Node3D:
	if body_mesh == null or rules == null:
		return null

	var broke: GDScript = load(BODY_BREAK_SCRIPT)
	_show_whole_body()
	# Stripped first: the pieces are copies of the drawn meshes and must not glow.
	FcBodyGlow.strip(self)
	var before: Array = broke.visible_meshes(body_mesh)  # perf-lint: allow untyped_array the element type lives in a script loaded by path
	var made: Node3D = broke.break_apart(
		body_mesh, get_parent(), rules, global_position, direction, p_seed, true, critical
	)

	if made != null:
		_went_down()
		# A person's limbs are baked off its skin and its bones shrunk; the respawn mends them.
		_severed = figure != null
		for mesh in before:
			if not mesh.visible:
				_broken.append(mesh)
		_tail_changed()
		if held != null and not body_mesh.visible:
			held.visible = false

	FcBodyGlow.sync(self)
	return made

## This player's body falls: a ragdoll of what is drawn, built in [param yard] as [param death] says, hidden until [method _mend_body].
## Client side; null when the style hides bodies. [param gun_prop] false leaves the gun to a real dropped weapon.
# hot-script: once a death.
func fall_body(yard: Node3D, death: GSPlayerDeath, gun_prop: bool = true) -> Node3D:
	if yard == null or body_mesh == null or not body_mesh.is_inside_tree():
		return null
	# Already down and hidden: copying it again would build a second ragdoll from hidden meshes.
	if _fell and not body_mesh.visible:
		return null
	_show_whole_body()
	# The gun leaves the body first: copied into the ragdoll it stays on end in the raised hand.
	var gun_shown := held != null and held.visible
	if gun_shown and gun_prop:
		var _dropped: Variant = yard.drop_prop(held, controller.state.velocity)
	if gun_shown:
		held.visible = false
	FcBodyGlow.strip(self)
	var made: Node3D = yard.spawn(body_mesh, death, controller.state.velocity)
	_ragdoll = made as GSPlayerRagdoll
	_fell = made != null or not body_mesh.visible
	if _fell:
		_went_down()
	if held != null and not _fell:
		held.visible = gun_shown
	FcBodyGlow.sync(self)
	return made

## The ragdoll the last [method fall_body] built.
var _ragdoll: GSPlayerRagdoll = null

## Ragdoll and break pieces copy the bones as drawn; your own are headless, legs only or shadow only until made whole.
# hot-script: once a death.
func _show_whole_body() -> void:
	if figure != null:
		figure.hide_head = false
		figure.first_person = OWN_VIEW_THIRD
	if _first_person != null:
		_first_person.restore()

## Where this player's fallen body is now; Vector3.INF when there is none.
func body_spot() -> Vector3:
	if not is_instance_valid(_ragdoll) or not _ragdoll.is_inside_tree():
		return Vector3.INF
	return _ragdoll.centre()

## An administrator's `beacon`: a ring, column and ping every client gets until turned off. Set on the server,
## replicated as `FcPlayerNet.net_beacon`, drawn in [method present].
var beacon: bool = false:
	set(v):
		beacon = v
		_tail_changed()

## Whether to draw the spawn-protection bubble round this player. The server decides it (protected and
## `spawn_protection_bubble`) and replicates it (`FcPlayerNet.net_protected`).
var protected_view: bool = false:
	set(v):
		protected_view = v
		# Hidden here, not only in [method _present_bubble]: a thinned body may not be presented for a while.
		if not v and protection_bubble != null:
			protection_bubble.sync(false)
		_tail_changed()

## The bubble node while one is drawn. See [method _present_bubble].
var protection_bubble: GSSpawnBubble3D = null:
	set(v):
		protection_bubble = v
		_tail_changed()

## The marker [member beacon] draws, while it does. Client side; built and freed by
## [method present].
var beacon_marker: GSFxBeacon = null:
	set(v):
		beacon_marker = v
		_tail_changed()

## The meshes a body break hid, so a respawn can draw them again (its writers call [method _tail_changed]). Client side.
var _broken: Array[MeshInstance3D] = []
var _severed: bool = false:
	set(v):
		_severed = v
		_tail_changed()

## This player's body went down as a ragdoll (or was hidden by the server's style), so a
## respawn has to draw it again. Client side.
var _fell: bool = false:
	set(v):
		_fell = v
		_tail_changed()

## A remote body is not drawn with the camera nearer than this to its middle (m; [member GeometryInstance3D.visibility_range_begin]): a standing eye is
## about 0.5 m above the middle, so 0.6 is the camera within about 0.3 m of the body's axis. 0 turns it off.
static var near_hide_m := 0.6
## A new figure still waits for [method _apply_near_hide].
var _near_hide_due := false

## True when the crest stays level whatever the head does ([constant FcAvatars.LEVEL_CRESTS]).
var _crest_level := false:
	set(v):
		_crest_level = v
		_tail_changed()

## Whether the native anim gate holds this body's gate counters (the script's `_anim_*` and `_still_*` go stale until
## [method FcPlayer._gate_take_back]); seeded from them when it takes the body over.
var _gate_native := false
## The last [method _tail_wanted] told to the native frame rest.
var _tail_told := false

## Whether [method _present_tail] has work for this body while it is alive (a dead one always has).
func _tail_wanted() -> bool:
	return _crest_level or respawn_at.x != INF or _respawn_hidden or beacon or beacon_marker != null or protected_view \
			or protection_bubble != null or _severed or _fell or not _broken.is_empty()

## Tells the native frame rest (`GSSimRemoteRender.rest`) that this body's tail has work, or no longer has.
func _tail_changed() -> void:
	if not _gate_native or _render == null or not _render_due_ready():
		return
	var want := _tail_wanted()
	if want != _tail_told:
		_tail_told = want
		_render.rest_set(get_instance_id(), want)

## Where a respawn put this remote player, while the body drawn (delayed behind the snapshots) has not got there yet; INF when none is waited for. The
## health and the protection arrive with the snapshot, ahead of the drawn position: without this the respawned body, its shield bubble and its beacon showed
## at the death spot, or part-way through the glide to the spawn, for as long as the interpolation delay (seconds under server lag).
var respawn_at := Vector3.INF:
	set(v):
		respawn_at = v
		_tail_changed()
var _respawn_since_ms := 0
## Set by [method _present_tail] each frame: the drawn body is not at its respawn yet, so nothing of it is drawn.
var _respawn_hidden := false:
	set(v):
		if v != _respawn_hidden:
			_respawn_hidden = v
			_tail_changed()
## How near the drawn body must be to count as at the spawn, and how long to wait for it before drawing anyway (a stalled stream).
const RESPAWN_ARRIVE_M := 1.5
const RESPAWN_WAIT_MS := 3000

## The snapshot that made this player alive again placed it at [param at].
func note_respawn(at: Vector3) -> void:
	respawn_at = at
	_respawn_since_ms = Time.get_ticks_msec()

## Whether the body drawn at [param drawn_at] is still on its way to the respawn [method note_respawn] noted; clears once it arrives or the wait runs out.
func respawn_waiting(drawn_at: Vector3) -> bool:
	if respawn_at.x == INF:
		return false
	if drawn_at.distance_to(respawn_at) < RESPAWN_ARRIVE_M or Time.get_ticks_msec() - _respawn_since_ms > RESPAWN_WAIT_MS:
		respawn_at = Vector3.INF
		return false
	return true

## Hides what is still showing of a body drawn before its respawn; [method _mend_body] draws it once [method respawn_waiting] lets go.
func _hold_for_respawn() -> void:
	if body_mesh == null or not body_mesh.visible:
		return
	body_mesh.visible = false
	if held != null:
		held.visible = false
	_fell = true
	_down_seen_dead = true

func _went_down() -> void:
	_down_at_ms = Time.get_ticks_msec()
	_down_seen_dead = not is_alive()
	if protection_bubble != null:
		protection_bubble.sync(false)

## Puts a broken or fallen body back together once the player is alive again: after this client saw
## them dead, or after a grace in case that snapshot never came (a respawn inside one snapshot gap).
# hot-script: the glow lines run only on a respawn.
func _mend_body() -> void:
	if not is_alive():
		_down_seen_dead = true
	if _respawn_hidden:
		return
	elif not _down_seen_dead and Time.get_ticks_msec() - _down_at_ms < DOWN_GRACE_MS:
		return
	if _severed and is_alive() and figure != null:
		_severed = false
		figure.mend()
		FcBodyGlow.sync(self)

	if _fell and is_alive() and body_mesh != null:
		_fell = false
		body_mesh.visible = true
		if held != null:
			held.visible = held_may_show()
		FcBodyGlow.sync(self)

	if _broken.is_empty() or not is_alive() or body_mesh == null:
		return

	for mesh in _broken:
		if is_instance_valid(mesh):
			mesh.visible = true

	_broken.clear()
	_tail_changed()
	body_mesh.visible = true
	FcBodyGlow.sync(self)

	if held != null:
		held.visible = held_may_show()

## Whether the held gun may be drawn: a live, standing body drawn near enough, whose own skin is drawn. A gun
## shown while the figure's skin was hidden (a camera fade or a break hides the skin, not the body) hung in the air.
func held_may_show() -> bool:
	# A rider's hands are on the controls, on the mounted gun or in the lap; their own gun cannot fire.
	if _riding != &"" or not is_alive() or _fell or beyond_figure or FcWeaponIcons.shared.sprites:
		return false
	if body_mesh != null and not body_mesh.visible:
		return false
	# A respawned body still in its death pose (the figure keeps it while in the air) lays its hand on the floor.
	if figure != null and figure.state == GSPlayerAnimState.DEAD:
		return false
	var skin: MeshInstance3D = figure.mesh() if figure != null else null
	return skin == null or skin.visible

## The node a held weapon hangs from, by the name [AwWorldModel] asks for: it takes any object answering
## `attachment(point)`. FC's avatar rig has no hand, so the player answers with one at chest height, right of centre.
func attachment(point: StringName) -> Node3D:
	if figure != null:
		# The person's own hand, which moves with its clips.
		return figure.attachment(point)

	if point != &"right_hand" or body_mesh == null:
		return null

	if _hand == null:
		_hand = Node3D.new()
		_hand.name = "RightHand"
		_hand.position = HAND_POSITION
		body_mesh.add_child(_hand)

	return _hand

## Somebody else's gun: the one they are holding, kicking when they use it.
##
## [b]Two sources, one picture.[/b] A mirrored player is read from what the snapshot said
## ([member mirror_weapon], the counter); a player this machine simulates — an offline
## bot, or everybody on a listen server — from its own rig. Drawing the second from a
## counter as well is what keeps both on one code path.
## The optional flat held sprite (`cl_weapon_sprites 1`), on the hand the model hangs from.
func _present_held_sprite(id: StringName) -> void:
	if not FcWeaponIcons.shared.sprites:
		if _held_sprite != null:
			_held_sprite.queue_free()
			_held_sprite = null
		return
	if _held_sprite == null:
		var hand := attachment(&"right_hand")
		if hand == null:
			return
		_held_sprite = FcSpriteWeapon.make(FcSpriteWeapon.Mode.HELD)
		hand.add_child(_held_sprite)
	_held_sprite.show_weapon(id)
	_held_sprite.visible = _held_sprite.visible and is_alive() and not beyond_figure

## [param remote]: a body this client only draws, whose gun build may wait for [method held_equip_allowed].
func _present_held(remote: bool = false) -> void:
	if held == null or replaying_gun:
		return

	var id := mirror_weapon
	var seq := mirror_fire_seq
	var kind := mirror_fire_kind
	var switching := mirror_switching
	var reloading := mirror_reloading

	if not mirrored and weapons != null and arsenal != null:
		var def := arsenal.current_def()
		id = def.id if def != null else &""
		seq = weapons.fire_seq % AwWeaponNet.FIRE_SEQ_WRAP
		kind = weapons.fire_kind
		switching = arsenal.is_switching()
		reloading = arsenal.is_reloading()

	var shown := held_may_show()
	held.visible = shown
	# Sub-spans only in a recording (FcFrameProbe.fine): this runs per drawn body per frame.
	var t_sprite := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	if _held_sprite != null or FcWeaponIcons.shared.sprites:
		_present_held_sprite(id)
	if t_sprite != 0: FcFrameProbe.lap(&"r_held_sprite", t_sprite)

	# A remote body over this frame's budget keeps its old gun and tries again next frame.
	if id != held.equipped() and (not remote or id == &"" or held_equip_allowed()):
		var t_equip := Time.get_ticks_usec()
		# Somebody else's reload is heard from their gun (fc-weapons API 90); the player's own view model voices theirs.
		held.set(&"reload_heard", remote)  # perf-lint: allow dynamic_call absent before fc-weapons API 90; once per equip
		var art: Variant = AwWeaponArtTable.table().get(id)
		_held_fitted = -1
		if art is AwWeaponVisual:
			var _drawn: GSResult = held.equip(art as AwWeaponVisual)
		else:
			held.clear()
		_tick_held()
		FcFrameProbe.add(&"r_held_equip", t_equip)

	_present_fitting(id)
	_follow_fore_end(reloading)

	var t_hooks := Time.get_ticks_usec() if FcFrameProbe.fine else 0
	# The hooks are told what the snapshot said; a remote gun whose switching/reloading/aim/charge/shown are what it was last told
	# (and whose model is the same) is not told again except every HELD_RETELL frames (a person's carry can appear late).
	var charge := mirror_charge if mirrored else 0.0
	var alive := is_alive()
	var state := (int(switching) | (int(reloading and alive) << 1) | (int(aim_held and not mirrored and alive) << 2)
		| (int(shown) << 3))
	if remote and _batch_held:
		_queue_held(id, state, seq, kind, charge, alive)
		return
	if _held_native:
		_held_take_back()
	_held_told += 1
	if remote and _held_told < HELD_RETELL and state == _held_told_state and charge == _held_told_charge \
			and id == _held_told_id and held.equipped() == id:
		_held_untold(state)
	else:
		_held_told = 0
		_held_told_state = state
		_held_told_charge = charge
		_tell_held(id, state, charge)
	if t_hooks != 0: FcFrameProbe.lap(&"r_held_hooks", t_hooks)
	_present_inspect(alive)

	var fired := AwWeaponNet.uses_between(_seen_fire_seq, seq)
	_seen_fire_seq = seq
	_held_fired(fired, kind)


## The held gun model's own `fore_end` node, for the figure's support hand (gs_player_char 102, `set_support_node`): the
## figure reads it at the arm IK from this frame's gun hand, so the hand closes on the real fore-end, not fc-weapons'
## foregrip point pulled short by its reach clamp. A model without an authored one has fc-weapons' stand-in (API 66, meta
## `aw_fore_end`) on the same support point, followed the same way: the grip point lagged the running gun hand a frame,
## 0.07 m off the fore-end (headless_figure_fore_end); the node is read from this frame's bone, 0.001 m. The wall run's
## worst hand jump stays 0.23 m (headless_figure_motion, limit 0.25; it was 0.37 m before fc-weapons moved the pull to the arm).
var _fore_gun: StringName = &"-"
var _fore_own: Node3D = null
## Whether a node was found: a freed `_fore_own` compares equal to null, so "found one and it is gone" needs this flag
## (capture 34: a freed fore-end handed to `set_support_node`).
var _fore_found := false
## The figure and node last told, so a rebuilt body, a new gun or a reload's end tells it again.
var _fore_figure: Node3D = null
var _fore_node: Node3D = null


func _follow_fore_end(reloading: bool) -> void:
	if figure == null or held == null:
		return
	var gun: StringName = held.equipped()
	if gun != _fore_gun or (_fore_found and not is_instance_valid(_fore_own)):
		_fore_gun = gun
		var got: Variant = held.get(&"_weapon")  # perf-lint: allow dynamic_call once per gun equipped
		var model: Node3D = got as Node3D if is_instance_valid(got) else null
		_fore_own = model.find_child("fore_end", true, false) as Node3D if model != null else null  # perf-lint: allow node_lookup once per gun model
		_fore_found = _fore_own != null
	if _fore_found and not is_instance_valid(_fore_own):
		_fore_own = null
	# Not while reloading: the hand leaves the fore-end for the well and the belt.
	var node: Node3D = null if reloading else _fore_own
	if figure != _fore_figure or node != _fore_node or (_fore_node != null and not is_instance_valid(_fore_node)):
		_fore_figure = figure
		_fore_node = node
		if figure.has_method(&"set_support_node"):  # perf-lint: allow dynamic_call once per figure and gun
			figure.call(&"set_support_node", node)  # perf-lint: allow dynamic_call once per figure and gun


## Runs or stops the held gun's own frame. A stopped gun still builds a model put off by the frame's build budget or
## still on its way with a late addon group (fc-weapons API 92).
func _tick_held() -> void:
	held.set_ticking(not _held_thin)


## Draws the held gun's attachments, and marks the hand (and the local rig) suppressed for FcAttach.wrap_report.
func _present_fitting(id: StringName) -> void:
	var code := mirror_fitted if mirrored else _held_code_cached()
	if held.equipped() != id:
		return
	if code == _held_fitted:
		return
	held.attachments = FcAttach.catalogue()
	held.on_fitted(code)
	_held_fitted = code
	_range_held()
	_held_suppressed = FcAttach.suppressed(id, code)
	held.set_meta(FcAttach.SUPPRESSED_META, _held_suppressed)
	if weapons != null:
		weapons.set_meta(FcAttach.SUPPRESSED_META, _held_suppressed)

## Gives every part of the held gun (attachments included) [member held_draw_range] as its draw distance.
func _range_held() -> void:
	if held_draw_range <= 0.0:
		return
	for part: Node in held.find_children("*", "GeometryInstance3D", true, false):
		(part as GeometryInstance3D).visibility_range_end = held_draw_range

## [method FcAttach.held_code] for this body's own arsenal, worked out again only when the held slot or its
## definition changes (`GSWeaponArsenal.fit` always puts a new definition in the slot). The code walks the whole
## attachments catalogue twice, and this runs per drawn body per frame: with varied bot guns it was ~0.6 ms a frame.
func _held_code_cached() -> int:
	var slot: GSWeaponSlot = arsenal.current() if arsenal != null else null
	var def: GSWeaponDef = slot.def if slot != null else null
	var cat: GSWeaponAttachments = arsenal.attachments if arsenal != null else null
	if slot != _held_code_slot or def != _held_code_def or cat != _held_code_cat:
		_held_code_slot = slot
		_held_code_def = def
		_held_code_cat = cat
		_held_code = FcAttach.held_code(arsenal)
	return _held_code

## Emitted when a world model is hung on the hand, with the player: a rebuilt body (a team switch) makes its gun
## afresh, so whoever wired the old one (the shot player's sharing) wires this one.
signal held_made(who: Node3D)

## Hangs a [AwWorldModel] on [method attachment]'s hand. Client side, with the body.
func _hold_weapon() -> void:
	if held != null:
		return

	held = load(WORLD_MODEL_SCRIPT).new()
	held.name = "Held"
	held.cast_shadow = held_shadows
	# The hands keep the carry pose through a switch, so the gun stays in them: hidden while switching, the judge saw a
	# swat's hands empty for about 10 frames with a muzzle spark at the chest.
	held.hide_while_switching = false

	if not held.attach_to(self):
		held.free()
		held = null
		return
	# Hidden until a present says it may show: a body built for a joiner while its player is dead
	# drew its gun at the hand's rest, in mid-air, until the first present reached it.
	held.visible = false
	_held_hooks = ((HELD_RELOADING if held.has_method(&"on_reloading") else 0)  # perf-lint: allow dynamic_call once per gun built
		| (HELD_AIMING if held.has_method(&"on_aiming") else 0)  # perf-lint: allow dynamic_call once per gun built
		| (HELD_CHARGE if held.has_method(&"on_charge") else 0)  # perf-lint: allow dynamic_call once per gun built
		| (HELD_SHOT_AIM if held.has_method(&"on_fired_at") else 0))  # perf-lint: allow dynamic_call once per gun built
	# A new gun processes; the thinning's record of the old one would keep the next switch from reaching it.
	_held_thin = false
	_refresh_crowd_bits()
	held_made.emit(self)

## What the drawn body wears for its side ([method FcTeamBodies.wear_key]; "" its own look), and the
## team and [member FcTeamBodies.version] it was last judged for.
var _team_worn := ""
var _team_judged := Vector2i(-1, -1)


## Rebuilds the body on a team switch, a `team_avatars` / `team_tint` change or a team mode starting or ending.
## Client side, once a frame; a dead player keeps the body it fell as (ragdoll and gibs are made of it).
func follow_team_body() -> void:
	var judged := Vector2i(team, FcTeamBodies.version)
	if judged == _team_judged or body_mesh == null or not is_alive():
		return
	_team_judged = judged
	if FcTeamBodies.wear_key(team, player_id, avatar) != _team_worn:
		rebuild_body()


## Throws away the drawn body and builds it again from [member avatar]. Client side.
func rebuild_body() -> void:
	if body_mesh == null:
		return
	remove_child(body_mesh)
	body_mesh.queue_free()
	body_mesh = null
	# The hand and the gun in it hung off the old body and went with it.
	_hand = null
	held = null
	_held_sprite = null
	figure = null
	attach_body_mesh(Color.WHITE, avatar)
	# Your own body is rebuilt after this frame's own-body pass (a team mode starting at a map vote, a side switch):
	# unpresented, the new figure drew whole around the eye, camo and team tint stretched over the screen until
	# the next frame, and the map load froze that frame (footage 1217 #19).
	if camera != null:
		present_own_body(own_body_mode)


## Builds the avatar's rig under [member body_mesh]. Returns whether anything drew.
func _wear(avatar: GSAvatar) -> bool:
	figure = load(FIGURE_SCRIPT).new()
	figure.name = "Person"
	figure.arms = load(FcPaths.rebase(FIGURE_ARMS_SCRIPT)).new()
	# A new figure has no carry class yet: forget the one the old figure was given.
	_figure_hold_kind = -1
	body_mesh.add_child(figure)
	_near_hide_due = true
	var height := controller.tunables.stand_height if controller != null and controller.tunables != null else FcPlayerTunables.stand_height_m()
	# In a team mode the side's own body (in a free-for-all one dealt by id), when it has one (fc_team_bodies.gd); else the player's look.
	_team_worn = FcTeamBodies.wear_key(team, player_id, avatar)
	if GSAddonApi.build_level("gs_player_char") >= GIRTH_LEVEL:
		figure.set(&"girth", FcPlayerTunables.avatar_girth)  # perf-lint: allow dynamic_call once per body built
	var look := FcTeamBodies.look_of(avatar, StringName("arena-player-%08d" % player_id), team, player_id)
	load(FcPaths.rebase(BODY_FINGERS_SCRIPT)).mend(look.body)
	figure.build(look, height)
	figure.arms.call(&"hold_up", figure)  # perf-lint: allow dynamic_call once per body built; a blade or grenade is held up in front
	var styled := GSAddonApi.build_level("gs_player_char") >= CARRY_STYLES_LEVEL
	if styled:
		figure.carry.set(&"class_styles", _carry_styles_high() if _head_high(figure, height) else _carry_styles())  # perf-lint: allow dynamic_call once per body built
	# own_body_back already trails the body as the view tips down; the figure own trail would double it.
	figure.own_look_down_back = 0.0
	# A drawn origin can sit about 0.5 m under the tread it stands on (a slow browser frame between two
	# ticks across a step, crouched): past the stock 0.45 m the lift ray starts under that floor, misses it,
	# and the body is drawn sunk to the waist. Drawing only; no hull fits under a floor this close above it.
	figure.floor_reach = FIGURE_FLOOR_REACH
	if controller != null and controller.tunables != null:
		# This game walks at about the stock run threshold: switch halfway between its walk and run.
		var t := controller.tunables
		var mid := t.max_speed * (1.0 + t.walk_speed_scale) * 0.5
		figure.set_run_speeds(mid, mid - 0.8)
		# This game's full run is a sprint: the run clip raced past 4x and popped a foot at full speed.
		figure.sprint_speed = 6.0
		# Its plain run (5.74 m/s) is past the shared run clip cap (5.5, 4.2 on its 1.37 m figure): every run played the sprint clip's deep lean.
		if styled:
			figure.set(&"run_clip_max_speed", RUN_CLIP_MAX_SPEED)  # perf-lint: allow dynamic_call once per body built

	if not figure.from_art:
		GSLog.debug(CHANNEL, "the people's art is missing; using the capsule", {"player": player_id})
		body_mesh.remove_child(figure)
		figure.queue_free()
		figure = null
		return false

	var crest := FcAvatars.crest_of(avatar)
	var crown: Node3D = figure.attachment(&"crest") if crest != null else null
	if crown != null:
		crown.add_child(crest)
		_crest = crest
		_crest_level = bool(crest.get_meta(&"level", false))
	elif crest != null:
		crest.free()

	return true

## Stops drawing a remote body the camera is inside (a teammate walking through the eye showed its insides). Called
## from the remote half of [method FcPlayer.present] only, so the local player's own body is never touched.
func _apply_near_hide() -> void:
	_near_hide_due = false
	if body_mesh == null:
		return
	for part: Node in body_mesh.find_children("*", "GeometryInstance3D", true, false):  # perf-lint: allow node_lookup once per body built
		var drawn := part as GeometryInstance3D
		if drawn.visibility_range_begin <= 0.0:
			drawn.visibility_range_begin = near_hide_m

## Something to see a remote player as.
##
## [b]An avatar when one is given, a capsule and a nose when one is not.[/b] The
## fallback is not a lesser case: a server with no gs-platform hands out nothing, a
## client that has not been told yet has nothing, and a player has to be visible in
## both. [FcAvatars.stock_avatar] closes most of that gap — it is a real document
## over the same schema, deterministic in the player id — so the capsule is what is
## left when even the schema is absent.
##
## [b]The avatar is what makes gs-user-avatar do anything here.[/b] Before this,
## `FcAvatars` built documents, `FcIdentity` resolved them and
## `FcPlayer` drew a coloured capsule — a value produced correctly and consumed by
## nobody, which is this family's most repeated shape and which the "a method whose
## name occurs once" detector is what caught.
func attach_body_mesh(colour: Color, avatar: GSAvatar = null) -> void:
	if body_mesh != null:
		return

	body_mesh = Node3D.new()
	body_mesh.name = "Body"
	add_child(body_mesh)
	follow_dirty = true
	glow_dirty = true
	glow_on = false
	_refresh_crowd_bits()

	if _wear(avatar):
		_hold_weapon()
		return

	_hold_weapon()

	var material := StandardMaterial3D.new()
	material.albedo_color = colour
	material.roughness = 0.85

	var trunk := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = FcPlayerTunables.radius_m()
	capsule.height = FcPlayerTunables.stand_height_m()
	trunk.mesh = capsule
	trunk.material_override = material
	trunk.position = Vector3(0.0, 0.9, 0.0)
	body_mesh.add_child(trunk)

	# A nose, so which way somebody is facing is visible from across the arena. Two
	# overlapping shapes need the smaller one OUTSIDE the larger or the silhouette is
	# one blob — game-playlot drew every NPC icon as a coloured bar that way.
	var nose := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.16, 0.16, 0.35)
	nose.mesh = box
	nose.material_override = material
	nose.position = Vector3(0.0, 1.5, -0.45)
	body_mesh.add_child(nose)

## Your own body in first person: [param mode] is GSPlayerViewRules' BODY_OFF, BODY_LEGS or
## BODY_FULL. Client side, for the player at this keyboard; placed each frame by [method present]
## at the drawn feet, so it moves with the interpolated eye. The held gun's world model stays hidden.
func present_own_body(mode: int, _yaw: float = 0.0) -> void:
	own_body_mode = mode
	if third_person and is_alive() and camera != null and camera.current:
		# Seen from behind: the whole body and the gun in its hands. Placed by `present`.
		if body_mesh == null:
			attach_body_mesh(Color.WHITE, avatar)
		if _first_person != null:
			_first_person.restore()
		if figure != null:
			figure.first_person = OWN_VIEW_THIRD
			figure.position = Vector3.ZERO
		body_mesh.visible = true
		_present_held()
		return

	# Wall running poses the legs against the wall: the thigh and shoe fill the view over the gun. No body then.
	if mode <= 0 or _fell or not is_alive() or camera == null or not camera.current or (controller != null and controller.state != null and controller.state.is_wall_running()) or _reload_hides_body():
		if _first_person != null:
			_first_person.restore()
		if figure != null:
			figure.first_person = OWN_VIEW_THIRD
		if body_mesh != null:
			body_mesh.visible = false
		if held != null:
			held.visible = false
		return

	if body_mesh == null:
		attach_body_mesh(Color.WHITE, avatar)
	if held != null:
		held.visible = false
	body_mesh.visible = true
	if figure != null:
		figure.first_person = OWN_VIEW_BODY if mode >= 2 else OWN_VIEW_LEGS
		# The shadow-only copy (head included) goes on its own layer, which the eye's flashlight leaves out.
		if _own_shadow_figure != figure and &"own_shadow_layers" in figure:  # gs-player-char 87; a shell below it draws the old shadow
			_own_shadow_figure = figure
			figure.set(&"own_shadow_layers", 1 << (OWN_SHADOW_LAYER - 1))  # perf-lint: allow dynamic_call once per figure
		# The eye never draws that layer: the shadow-only copy still reached the colour pass as a dark cut-out of the arms
		# beside the gun. The lights cast it.
		var own_bit := 1 << (OWN_SHADOW_LAYER - 1)
		if camera.cull_mask & own_bit:
			camera.cull_mask &= ~own_bit
		return
	if _first_person == null:
		_first_person = load(FIRST_PERSON_SCRIPT).new()
		_first_person.back_offset = 0.0
		# What to keep, by name: the box avatars' parts are not named what a hide list would guess.
		_first_person.shown_names = PackedStringArray(["leg", "foot", "shoe", "boot"])
	_first_person.apply(body_mesh)

## The weapons whose reload hides your own body in first person: a launcher reload brings the tube and the loading hand down
## past the chest, and the hips and legs drew under them (FC judge, launcher reload, #22266). Empty hides none.
static var reload_hides_body: Array[StringName] = [&"launcher", &"quad_launcher"]

## Whether the gun in hand is being reloaded and is one of [member reload_hides_body].
func _reload_hides_body() -> bool:
	if arsenal == null or reload_hides_body.is_empty() or not arsenal.is_reloading():
		return false
	var def := arsenal.current_def()
	return def != null and reload_hides_body.has(def.id)

## Extra metres your own body trails behind the eye while you are in the air: the jump clip tucks the knee and shoe up and forward to eye height, and they showed as a navy slab in front of the camera at the top of every jump (nightly anim-review-knife-1, real capture frames 9, 18, 27).
const AIRBORNE_BACK := 0.7

## The view pitch (degrees down) your own body starts trailing back at, the one it is fully back by, the curve between and
## the share of the cvar's distance used: at the narrow view (vertical fov, field of view setting 100) and at the wide one
## (setting 120), blended between. The disc closing the cut waist (gs-player-char's `OwnHipCap`) came on screen from about 45 down (a large brown dome, footage 5azh 12:08); a wider view sees it sooner, and at 60 down the feet must stay in view.
const LOOK_DOWN_VIEW := Vector2(84.0, 104.0)
const LOOK_DOWN_FROM := Vector2(50.0, 38.0)
const LOOK_DOWN_FULL := 88.0
const LOOK_DOWN_CURVE := Vector2(1.36, 1.2)
const LOOK_DOWN_SHARE := Vector2(1.0, 1.55)

## Where your own body stands behind the eye for a view pitch in degrees (negative is down).
func own_body_back(pitch: float) -> float:
	var base := FIRST_PERSON_BACK if own_body_mode >= 2 else FIRST_PERSON_BACK_LEGS
	var down := clampf(-pitch, 0.0, 90.0)
	var extra := first_person_look_down_back if look_down_back_override < 0.0 else look_down_back_override
	var fov := camera.fov if camera != null else LOOK_DOWN_VIEW.x
	var wide := clampf(inverse_lerp(LOOK_DOWN_VIEW.x, LOOK_DOWN_VIEW.y, fov), 0.0, 1.0)
	var from := lerpf(LOOK_DOWN_FROM.x, LOOK_DOWN_FROM.y, wide)
	var along := clampf((down - from) / (LOOK_DOWN_FULL - from), 0.0, 1.0)
	return base + extra * lerpf(LOOK_DOWN_SHARE.x, LOOK_DOWN_SHARE.y, wide) * pow(along, lerpf(LOOK_DOWN_CURVE.x, LOOK_DOWN_CURVE.y, wide))

## In first person: places your own body, when one is drawn, at the drawn feet behind the eye, with the wall-run roll.
func _place_own_body(drawn: GSFpsState, delta: float) -> void:
	if _tp_probe != null:
		_tp_probe.reset()
	if own_body_mode <= 0 or body_mesh == null or not body_mesh.visible:
		return
	_pose_body(drawn, drawn.yaw, delta)
	var back := own_body_back(drawn.pitch) + (0.0 if drawn.is_grounded() else AIRBORNE_BACK)
	var sink := own_body_sink(drawn)
	if own_body_mode == 1 and figure != null:
		back = OwnWaist.settle(camera, figure.skeleton(), body_mesh, drawn.position + Vector3(0.0, sink, 0.0), deg_to_rad(drawn.yaw), back)
	body_mesh.global_position = drawn.position + Basis(Vector3.UP, deg_to_rad(drawn.yaw)) * Vector3(0.0, sink, back)

## How far the eye is drawn below the drawn eye (metres, 0 or less): the stair step the eye is still easing out and the landing dip. The body sinks by the same: after a landing on a tread or ledge the eye sits that far under where the feet put it, and the knee and shoe come up in front of it (nightly anim-review-knife-1, the navy slab on the knife sheet's landing frames).
func own_body_sink(drawn: GSFpsState) -> float:
	var eye_y := controller.motor.eye_position(drawn).y if controller != null and controller.motor != null else drawn.position.y + eye_height()
	return minf(camera.global_position.y - camera_offset.y - eye_y, 0.0)

## What the body is doing now as [enum GSFpsState.Move] bits; remote players too (from the replicated state).
func move_flags() -> int:
	return controller.state.move_flags() if controller != null and controller.state != null else 0

## The light follows the rising edge of the switch bit, on the machine that decides (offline or the server).
func _flashlight_hands(pressed: bool, delta: float) -> void:
	var was := _flashlight_held
	var edge := pressed and not was
	_flashlight_held = pressed
	if flashlight_cfg == null:
		return
	if not flashlight_ready:
		flashlight_ready = true
		flashlight = FcFlashlight.starts_on(flashlight_cfg, flashlight_map)
	if rust_lamp:
		rust_lamp_due = true
		rust_lamp_press = pressed
		rust_lamp_was = was
		rust_lamp_alive = is_alive()
		return
	if edge and is_alive() and flashlight_cfg.enabled and GSFlashlightRules.allowed_on(flashlight_cfg, flashlight_map):
		flashlight = not flashlight and GSFlashlightRules.can_light(flashlight_cfg, flashlight_charge)
	if flashlight_cfg.battery:
		flashlight_charge = GSFlashlightRules.step_charge(flashlight_cfg, flashlight_charge, flashlight, delta)
		if flashlight and flashlight_charge <= 0.0:
			flashlight = false


