extends RefCounted
## The team-mate glow on a player's body. The glow is a material overlay (gs-ui's GSTeamGlow), so it is put on and taken
## off on events (a build, a side change, a death, a respawn, a switch) and nothing of it runs per frame.

const FcNewerApi := preload("fc_newer_api.gd")
const TagRules := preload("fc_name_tag_rules.gd")
const PlayerState := preload("fc_player_state.gd")
## gs_ui level with GSTeamGlow.
const GLOW_LEVEL := 42

## What the last [method sync_team] judged: the viewer, their side and the switches.
static var _judged := Vector3i(-2, -2, -1)


## Puts the glow on [param body] or takes it off as the rules say now. A broken or fallen body wears none.
# hot-script: event driven (a build, a side change, a death, a respawn, a switch).
static func sync(body: Object) -> void:
	var mate := TagRules.is_teammate(body.player_id, body.team)
	body.see_through = mate and TagRules.through_walls_on()
	if body.body_mesh == null or GSAddonApi.build_level("gs_ui") < GLOW_LEVEL:
		return
	if mate and TagRules.highlight_on() and not body._fell and body._broken.is_empty() and not body._severed:
		var skip: Array[Node] = []  # perf-lint: allow alloc only on a change
		if body.held != null:
			skip.append(body.held)
		FcNewerApi.call_static(&"GSTeamGlow", &"apply", [body.body_mesh, TagRules.FRIEND_COLOUR, body.see_through, skip])  # perf-lint: allow alloc only on a change
		body.glow_on = true
	else:
		strip(body)


# hot-script: event driven, with [method sync].
static func strip(body: Object) -> void:
	if not body.glow_on:
		return
	body.glow_on = false
	if body.body_mesh != null:
		FcNewerApi.call_static(&"GSTeamGlow", &"clear", [body.body_mesh])  # perf-lint: allow alloc only on a change


## Dresses a warm-up figure in the glow, and returns what to warm, so the shaders
## compile behind the loading cover and not on the first team-mate.
static func warm(person: Node, through_walls: bool) -> Array:
	if GSAddonApi.build_level("gs_ui") >= GLOW_LEVEL:
		FcNewerApi.call_static(&"GSTeamGlow", &"apply", [person, TagRules.FRIEND_COLOUR, through_walls])
	return GSRenderWarmup.collect(person)


## Sweeps [param bodies] when who is looking, a switch, or a body changed, and tells [param lod] (gs-sim) which bodies
## no wall may drop.
# hot-script: one key compare a frame; the sweep runs only on a change.
static func sync_team(bodies: Array, lod: Object) -> void:  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
	var flags := (1 if TagRules.highlight_on() else 0) | (2 if TagRules.through_walls_on() else 0) | (4 if lod != null else 0)
	var judged := Vector3i(TagRules.viewer_id, TagRules.viewer_team, flags)
	if judged == _judged and not PlayerState.glow_dirty:
		return
	_judged = judged
	PlayerState.glow_dirty = false
	var through := PackedInt64Array()
	for body in bodies:
		sync(body)
		if body.see_through:
			through.append(body.get_instance_id())
	# An older gs-sim has no list; its own occluder test then drops a team-mate's body behind a wall, as before.
	if lod != null and lod.has_method(&"set_always_shown"):  # perf-lint: allow dynamic_call only on a change
		lod.set_always_shown(through)
