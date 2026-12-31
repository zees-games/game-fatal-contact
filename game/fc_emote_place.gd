extends RefCounted

const FcGame := preload("fc_game.gd")

## Where a player who plays a looping emote stands, for [GSGameAvatarActionRelay]: a shot, a reload or a switch ends the
## emote on every figure (FcPlayerFigure), so it must read as "left the spot" here too, or a late joiner is told of a dance
## that is over. Asked a few times a second, for looping players only.

## Further than any [member GSGameAvatarActionRelay.move_tolerance], a shot.
const SHOT_STEP := 1000.0


## The spot, moved by every shot fired since; null while the hands are busy or nobody is there.
static func of(game: FcGame, server: GSServer, peer: int) -> Variant:
	var session: GSClientSession = server.session_of(peer) if server != null else null
	var player := game.player_for(session.userid) if session != null and game != null else null
	if player == null or player.controller == null or player.controller.state == null:
		return null
	if player.arsenal != null and (player.arsenal.is_reloading() or player.arsenal.is_switching()):
		return null
	var shots := float(player.weapons.fire_seq) if player.weapons != null else 0.0
	return player.controller.state.position + Vector3(0.0, shots * SHOT_STEP, 0.0)
