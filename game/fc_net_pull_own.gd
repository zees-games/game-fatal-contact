extends RefCounted
## The whole [method FcPlayerNet.pull] of one player in one gs-sim call ([code]GSSimOwnPull.run[/code]): movement with its
## hold, weapon, exact copy and the rest. Every pull a net makes by itself; the server's roster is [code]fc_net_pull_batch.gd[/code]'s.

const FcNetPullWeapons := preload("fc_net_pull_weapons.gd")

## gs-sim's [code]GSSimOwnPull[/code], made once.
static var native: Object = setup()


static func setup() -> Object:
	var out: Object = ClassDB.instantiate(&"GSSimOwnPull")
	# No net is asked whether it is stock: all pull here.
	out.setup(Callable(), FcNetPullWeapons.fitted_code)
	return out
