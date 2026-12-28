extends RefCounted
## The team-mate glow on a player's body. The glow is a material overlay (gs-ui's GSTeamGlow), so it is put on and taken
## off on events (a build, a side change, a death, a respawn, a switch) and nothing of it runs per frame.

const FcNewerApi := preload("fc_newer_api.gd")
const TagRules := preload("fc_name_tag_rules.gd")
const PlayerState := preload("fc_player_state.gd")
const FcSideLoops := preload("fc_side_loops.gd")
## gs_ui level with GSTeamGlow.
const GLOW_LEVEL := 42

## GSSimFcGlow: who wears it, and what the last team sweep judged.
static var _native: Object = null


## Puts the glow on [param body] or takes it off as the rules say now. A broken or fallen body wears none.
static func sync(body: Object) -> void:
	var judge := _judge()
	if judge != null:
		judge.sync(_script(), TagRules, body, GSAddonApi.build_level("gs_ui") >= GLOW_LEVEL)


## Puts [param body]'s overlay on or takes it off, as [method sync] judged it.
static func dress(body: Object, wears: bool) -> void:
	if not wears:
		strip(body)
		return
	var skip: Array[Node] = []  # perf-lint: allow alloc only on a change
	if body.held != null:
		skip.append(body.held)
	FcNewerApi.call_static(&"GSTeamGlow", &"apply", [body.body_mesh, TagRules.FRIEND_COLOUR, body.see_through, skip])  # perf-lint: allow alloc only on a change
	body.glow_on = true


static func _judge() -> Object:
	if _native == null:
		_native = FcSideLoops.make_native(&"GSSimFcGlow", &"sync_team")
	return _native


## This script, for gs-sim to call back.
static func _script() -> Object:
	return preload("fc_body_glow.gd")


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
static func sync_team(bodies: Array, lod: Object) -> void:  # perf-lint: allow untyped_array the plain VarArray FcClient already holds
	var judge := _judge()
	if judge != null:
		judge.sync_team(_script(), TagRules, PlayerState, bodies, lod, GSAddonApi.build_level("gs_ui") >= GLOW_LEVEL)
