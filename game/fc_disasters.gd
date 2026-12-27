extends Node
## Natural disasters in a match: the addon's manager and director with this game's players, damage and rounds.
## Made by `fc_air.gd` only once disasters are on, or a server announces one, so a match without them loads nothing.
## The air steps this on the game tick; neither addon node runs a process of its own.

const FcContent := preload("fc_content.gd")

var game = null
var manager: GSDisasterManager = null
## Server side only.
var director: GSDisasterDirector = null

var _on := false


# hot-script: once per game
func begin(owner: Node, authority: bool, send: Callable) -> void:
	game = owner
	manager = GSDisasterManager.new()
	manager.name = "Manager"
	manager.config = GSDisasterConfig.new()
	manager.config.director_enabled = true
	manager.authority = authority
	manager.bounds_fn = _bounds
	manager.players_fn = _living
	manager.player_push_fn = _push
	if authority:
		manager.send_fn = send
		manager.damage_fn = _damage
	var world := Node3D.new()  # The manager's parent is where it draws; the game itself is no Node3D.
	world.name = "World"
	add_child(world)
	world.add_child(manager)
	manager.set_physics_process(false)
	if authority:
		director = GSDisasterDirector.new()
		director.name = "Director"
		director.manager = manager
		add_child(director)
		director.set_physics_process(false)
	game.map_changed.connect(func(_map: Variant) -> void:
		manager.stop()
		manager.forget_bounds())


## The operator's settings. Off ends what is running.
func configure(on: bool, frequency: float) -> void:
	if director == null:
		return
	director.frequency = frequency
	if _on == on:
		return
	_on = on
	if on:
		director.round_started()
	else:
		manager.stop()


func round_started() -> void:
	if director != null and _on:
		director.round_started()


# hot-script: the addon's own step, once a tick and only while disasters are on
func step(delta: float) -> void:
	if director != null and _on:
		director.step(delta)
	if manager.active_count() > 0:
		manager.step(delta)


func _living() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for player in game.players():
		if player.is_alive():
			out.append(player)
	return out


func _damage(target: Object, amount: float, at: Vector3, _event: GSDisasterEvent) -> void:
	if not (target is Node) or not (&"player_id" in target) or not target.is_alive():
		return
	var hit := GSDamage.make(0, target.player_id, amount, game.combat.damage_type(FcContent.DAMAGE_WORLD))
	hit.point = at
	game.combat.apply_damage(hit)


func _push(player: Node3D, dv: Vector3, _event: GSDisasterEvent) -> void:
	if &"controller" in player and player.controller != null:
		player.controller.apply_external_velocity(dv)


func _bounds() -> AABB:
	if game == null or game.map == null:
		return AABB()
	var map = game.map
	if map.bounds.has_volume():
		return map.bounds
	# A box map keeps its size as an extent and a wall height.
	return AABB(Vector3(-map.extent, map.floor_y, -map.extent), Vector3(map.extent * 2.0, maxf(map.wall_height, 4.0), map.extent * 2.0))
