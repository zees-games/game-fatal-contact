extends RefCounted

## A remote player's movement-only snapshot hook done inside gs-sim's snapshot batch (cvar [code]cl_native_state_mirror[/code]): the library writes the packed state, pitch, tick and body position itself.
## [method FcPlayerNet._net_state_applied] still runs when anything else changed or a guard below fails, and always without the library's binding, on the web or with the cvar off.

static var enabled := true

## The client configs given the switch, held weakly: a config belongs to its [GSNetManager].
static var _configs: Array[WeakRef] = []


## Called with a client's [GSNetConfig] before its netcode starts. Nothing on a gs-net without [code]state_mirrors[/code] (API 35).
static func adopt(config: Object, groups_on: bool) -> void:
	if &"state_mirrors" in config:
		_configs.append(weakref(config))
		apply(groups_on)


## [param groups_on] is [member FcPlayerNet.native_snapshot]: with it off every hook does every push, so none is mirrored.
static func apply(groups_on: bool) -> void:
	var kept: Array[WeakRef] = []
	for ref in _configs:
		var config: Object = ref.get_ref()
		if config != null:
			config.set(&"state_mirrors", enabled and groups_on)
			kept.append(ref)
	_configs = kept


## Hands [param sync]'s hook to the batch of [param net]. False when this library or gs-net cannot take it, which does not change while the client runs.
static func bind(sync: Object, net: Object, body: Node3D, state: Object, guards: Array, timer_scale: float, copies: Array) -> bool:  # perf-lint: allow untyped_array passed to a Rust #[func] VarArray param (typed fails, error 1337)
	var interpolator: Variant = net.get(&"interpolator")  # perf-lint: allow dynamic_call once per remote player, by name for an older gs-net
	var batch: Variant = (interpolator as Object).get(&"snapshot_batch") if interpolator is Object else null  # perf-lint: allow dynamic_call once per remote player
	if not batch is Object or not (batch as Object).has_method(&"bind_state_mirror"):
		return false
	if not bool((batch as Object).call(&"bind_state_mirror", sync, state, body, &"last_state_tick", guards, timer_scale)):  # perf-lint: allow dynamic_call once per remote player
		return false
	# Without it (gs-net before API 40) the mirror does the movement alone, and any other change runs the hook.
	if copies_on and (batch as Object).has_method(&"bind_state_copies"):  # perf-lint: allow dynamic_call once per remote player
		(batch as Object).call(&"bind_state_copies", sync, copies)  # perf-lint: allow dynamic_call once per remote player
	return true


## [code]--cl_native_state_copies 0[/code], or [code]?cl_native_state_copies=0[/code] on a page: a change of [method copies_of]'s declarations runs the script hook.
static var copies_on: bool = preload("fc_frame_probe.gd").launch_value("cl_native_state_copies") != "0"


## What [method FcPlayerNet._net_state_applied] only copies onto [param player], as [code]GSNetSnapshotBatch.bind_state_copies[/code] takes it: `[property, object, target, offset, as float]`.
## [code]net_alive[/code] is not here: a death or a respawn is the hook's. [param unarmed]: the copy holds no weapon, so a shot only moves the mirror fields; else [method FcPlayerNet._push_weapons] may owe its arsenal a push.
static func copies_of(player: Object, health: Object, unarmed: bool) -> Array:  # perf-lint: allow untyped_array passed to a Rust #[func] VarArray param (typed fails, error 1337)
	var rows: Array = [  # perf-lint: allow all once per remote player, passed to a Rust #[func] VarArray param (typed fails, error 1337)
		[&"net_health", health, &"health", 0, true],
		[&"net_armour", health, &"armour", 0, true],
		[&"net_blind", player, &"blinded", 0, false],
		[&"net_challenge", player, &"challenge", -1, false],
		[&"net_challenge_value", player, &"challenge_value", 0, false],
		[&"net_app_points_on", player, &"app_points_on", 0, false],
		[&"net_app_points", player, &"app_points", 0, false],
		[&"net_chute", player, &"chute_worn", 0, false],
		[&"net_aiming", player, &"mirror_aiming", 0, false],
		[&"net_beacon", player, &"beacon", 0, false],
		[&"net_flashlight", player, &"flashlight", 0, false],
		[&"net_protected", player, &"protected_view", 0, false],
		[&"net_invulnerable", player, &"invulnerable_view", 0, false],
	]
	if unarmed:
		rows.append([&"net_fire_seq", player, &"mirror_fire_seq", 0, false])  # perf-lint: allow alloc once per remote player
		rows.append([&"net_fire_kind", player, &"mirror_fire_kind", 0, false])  # perf-lint: allow alloc once per remote player
		rows.append([&"net_switching", player, &"mirror_switching", 0, false])  # perf-lint: allow alloc once per remote player
		rows.append([&"net_reloading", player, &"mirror_reloading", 0, false])  # perf-lint: allow alloc once per remote player
	return rows


static func bind_cvars(add_cvar: Callable, groups_on: Callable) -> void:
	var cv: GSConVar = add_cvar.call("cl_native_state_mirror", "1" if enabled else "0",
		"1: a remote player's snapshot that changed only its movement is applied inside gs-sim's snapshot batch (bit for bit with the script); 0: the script hook",
		GSConVar.FLAG_ARCHIVE)
	cv.with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			enabled = new_value.to_float() >= 0.5
			apply(bool(groups_on.call())))
