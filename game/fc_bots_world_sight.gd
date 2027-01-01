extends "fc_bots_world_nav.gd"
## The bots' sight: gs-sim's GSSimFcSight asks the map's PVS ([code]fc_bot_pvs.gd[/code]), the smoke, the jail glass rule
## and one ray, on the main thread or on a worker. [code]fc_bots_world.gd[/code]'s World is this with the contacts.


class SightWorld:
	extends NavWorld

	# native-twin: GSSimFcSight.look
	func line_of_sight(from: Vector3, to: Vector3) -> bool:
		return _sight.look(self, from, to)

	## gs-bot's hook: the native ray's [code]clear[/code] when this world's sight is one plain engine ray (a plain physics
	## or glass trace; smoke and the jail glass rule go with it), else [method line_of_sight].
	# native-twin: GSSimFcSight.callable
	# hot-script: rules runs at load, on an event or for tools. Per-tick work here: WRITE IT IN RUST.
	func sight_callable() -> Callable:
		return _sight.callable(self)

	func _on_map_changed(_map: Object) -> void:
		_sight.forget()
		_ways.forget()
