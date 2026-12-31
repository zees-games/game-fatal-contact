extends GSSimFcKillViewNode

## The kill view's pool of killers' arm rigs, split out of fc_kill_pov_view.gd: built ahead (in stages where
## gs-player-char has GSPlayerViewArms.build_step), parked outside the tree, and taken by the kill that needs one.

const FcViewArms := preload("fc_view_arms.gd")
const FcTeamBodies := preload("fc_team_bodies.gd")
## Most view models kept parked between kills (each holds one weapon, built).
const RIGS := 4
## Longest a kill waits for its killer's part-built rig before another is dressed instead.
const FINISH_WAIT_MS := 200
## The game whose `fp_arms` rule may put one arm set on everybody (see FcViewArms.arm_set_look).
var rules: Object = null
var _arm_set: Array = []
## Arm rigs parked outside the tree as [key, rig], oldest first, each built with one killer's look ("" a stock
## spare): a kill by anyone parked moves nodes and builds nothing (an arms build was 25-33 ms of a web frame, at the
## kill and again for the old stock spare 0.5 s on). Past [constant RIGS] the oldest goes.
var _parked_arms: Array = []
## A killer's arm rig mid-way through a staged build (GSPlayerViewArms.build_step, gs-player-char 67), and its key.
var _building_arms: GSPlayerViewArms = null
var _building_key := ""
## The killer asked for while another's arm rig was being built; prepared when that one is parked.
var _next_killer := 0
## The half-built rig a killer's own set aside, as [key, rig]; it goes on once theirs is parked.
var _aside_arms: Array = []
## The bodies whose arms were built once, so their stripped mesh is cached and any later rig of theirs is cheap.
var _built_bodies: Dictionary[StringName, bool] = {}
## The scratch view model building a gun in stages before a parked one takes it, the gun, and the one asked for meanwhile.
var _stage_rig: AwViewModel = null
var _stage_art: AwWeaponVisual = null
var _next_art: AwWeaponVisual = null


static func _live(node: Variant) -> bool:
	return node != null and is_instance_valid(node) and not (node as Node).is_queued_for_deletion()


## True while a killer's arm rig or a gun is part built; the warm-up then steps it every frame instead of every 24th.
func arms_building() -> bool:
	return _building_arms != null or _stage_art != null


## The killers whose arm rigs wait parked, oldest first ("" is the stock spare; tests, the load timeline).
func parked_arms() -> Array:
	_prune_arms()
	var out: Array = []
	for entry: Array in _parked_arms:
		out.append(entry[0])
	return out


## The kill's killer, read from the kill view (its describe) or the final killcam (its last kill); 0 when neither says.
static func killer_of(target: Object) -> int:
	if target == null:
		return 0
	if target.has_method(&"describe"):
		var said: Variant = target.call(&"describe")
		if said is Dictionary and (said as Dictionary).has("killer"):
			return int(said["killer"])
	var buffer: Variant = target.get(&"buffer")
	if buffer is Object and (buffer as Object).has_method(&"last_event"):
		var kill: Variant = (buffer as Object).call(&"last_event", &"kill")
		if kill is Dictionary and (kill as Dictionary).has("data"):
			var data: Variant = kill["data"]
			if data is Dictionary:
				return int((data as Dictionary).get("killer", 0))
	return 0


## [key, look] for player [param id] of [param game], keyed like the live view's own arms.
static func look_for(game: Object, id: int) -> Array:
	var key := StringName("arena-player-%08d" % id)
	var player: Variant = game.call(&"player_for", id) if id != 0 and game != null and game.has_method(&"player_for") else null
	var avatar: GSAvatar = (player as Object).get(&"avatar") as GSAvatar if player is Object else null
	# A team body is part of the key, so a killer who changed sides is a rebuild of the parked rig.
	var team := int((player as Object).get(&"team")) if player is Object else -1
	var wear := FcTeamBodies.wear_key(team, id, avatar)
	var look := FcTeamBodies.look_of(avatar, key, team, id)
	# A team body's arms as the live view draws them (FcViewArms.team_look).
	return [String(key) if wear == "" else String(key) + "|" + wear, look if wear == "" else FcViewArms.arms_of(look)]
