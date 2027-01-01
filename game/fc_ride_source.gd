extends RefCounted

## What `fc_surf.gd` and FcGame's tick ask of the recorded rides ([code]fc_surf_rides.gd[/code], which
## extends this): a base they can name without preloading the recorder, which preloads it back and
## names gs-bot-record's classes. Every method here is a no-op; the recorder overrides them.


## One of edge [param _edge_id]'s rides if a recording is among them; otherwise empty.
# hot-script: hook the base answers nothing; a ride source overrides it. Per-tick work here: WRITE IT IN RUST.
func pick(_edge_id: int) -> Dictionary:
	return {}


## Writes one recorded action into a bot's intent.
func decode(_action: PackedFloat32Array, _state: Variant, _intent: GSBotIntent) -> void:
	pass


## Whether this tick records anything: false here.
func begin_tick() -> bool:
	return false


## Before any of [param _ids] in [param _players] simulates a tick [method begin_tick] answered true for.
func before_all(_ids: Array[int], _players: Variant) -> void:
	pass


## After [param _player] simulated a tick with [param _command]. Asked only of a source that has no native
## [code]watch[/code] (the recorder has one, so this is for a source of a script's own).
func after(_id: int, _player: Object, _command: GSFpsCommand, _tick: int) -> void:
	pass


## Once a frame.
func process(_delta: float) -> void:
	pass


## Breaks the callables pointing back at the recorder.
func release() -> void:
	pass
