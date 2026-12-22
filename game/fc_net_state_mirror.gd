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
static func bind(sync: Object, net: Object, body: Node3D, state: Object, guards: Array, timer_scale: float) -> bool:  # perf-lint: allow untyped_array passed to a Rust #[func] VarArray param (typed fails, error 1337)
	var interpolator: Variant = net.get(&"interpolator")  # perf-lint: allow dynamic_call once per remote player, by name for an older gs-net
	var batch: Variant = (interpolator as Object).get(&"snapshot_batch") if interpolator is Object else null  # perf-lint: allow dynamic_call once per remote player
	if not batch is Object or not (batch as Object).has_method(&"bind_state_mirror"):
		return false
	return bool((batch as Object).call(&"bind_state_mirror", sync, state, body, &"last_state_tick", guards, timer_scale))  # perf-lint: allow dynamic_call once per remote player


static func bind_cvars(add_cvar: Callable, groups_on: Callable) -> void:
	var cv: GSConVar = add_cvar.call("cl_native_state_mirror", "1" if enabled else "0",
		"1: a remote player's snapshot that changed only its movement is applied inside gs-sim's snapshot batch (bit for bit with the script); 0: the script hook",
		GSConVar.FLAG_ARCHIVE)
	cv.with_min(0.0).with_max(1.0).changed.connect(
		func(_old: String, new_value: String) -> void:
			enabled = new_value.to_float() >= 0.5
			apply(bool(groups_on.call())))
