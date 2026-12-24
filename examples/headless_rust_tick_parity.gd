extends "headless_settled_parity.gd"
## The Rust tick (cvar sv_rust_tick: weapon turns, hitscan shots and their damage in gs-sim's GSSimWorld) against the script's:
## the settled suite's bot match played on and off, every player's movement, vitals, magazine and score each tick, to the bit.

const RUST_SECTIONS := 1
const RUST_CHECKS := 6
const FIELDS: Array[String] = ["position.x", "position.y", "position.z", "velocity.x", "velocity.y", "velocity.z", "yaw", "pitch",
	"health", "armour", "alive", "magazine", "kills", "deaths"]

var _ticks: Array[PackedFloat64Array] = []
## [weapon turns taken, shots traced, hits, kills, shots left in script] of the match being played.
var _took: Array[int] = [0, 0, 0, 0, 0]


func _run() -> void:
	print("game-fatal-contact: sv_rust_tick 1 and 0 play the same match to the bit")
	_entered += 1
	var was := _cvars()
	var was_rust := FcRustTick.enabled
	var script := await _match(false)
	var again := await _match(false)
	var rust := await _match(true)
	FcRustTick.enabled = was_rust
	_restore(was)
	_check(script[0].size() == int(SECONDS * TICK_RATE), "the match was played (%d ticks)" % script[0].size())
	_check(_hurt(script[0]), "someone was hurt in it")
	_check(_differs(script[0], again[0]).is_empty(), "the script's match repeats itself", _differs(script[0], again[0]))
	_check(script[1][0] == 0 and script[1][1] == 0, "with it off gs-sim took no weapon turn and traced no shot (%s)" % [script[1]])
	_check(rust[1][0] > 0 and rust[1][1] > 0 and rust[1][2] > 0, "with it on it took turns, shots and hits (%s)" % [rust[1]])
	_check(_differs(script[0], rust[0]).is_empty(), "both play the same match to the bit", _differs(script[0], rust[0]))
	_completed += 1
	_report_sections(_entered, _completed, RUST_SECTIONS, RUST_CHECKS)


## One match with the other native lanes as shipped: [each tick's rows, what gs-sim took].
func _match(rust: bool) -> Array:
	_ticks = []
	_took = [0, 0, 0, 0, 0]
	FcRustTick.enabled = rust
	var _played := await _play(true, false, true, 1, true, 1)
	return [_ticks, _took]


func _watch(game: FcGame, players: Array, _tick_index: int, _row: PackedFloat64Array) -> void:
	var guns := game._rust_tick.guns
	var shots := guns.shots.native
	_took = [guns.turns, shots.shots if shots != null else 0, shots.hits if shots != null else 0, shots.kills if shots != null else 0, guns.shots.scripted]
	var row := PackedFloat64Array()
	for p: FcPlayer in players:
		var s: GSFpsState = p.controller.state
		var gun := p.arsenal.current()
		var score := game.match_node.scoreboard.find(p.score_key)
		row.append_array([s.position.x, s.position.y, s.position.z, s.velocity.x, s.velocity.y, s.velocity.z, s.yaw, s.pitch,
			p.health.health, p.health.armour, float(p.health.alive), gun.magazine if gun != null else -1,
			score.kills if score != null else 0, score.deaths if score != null else 0])
	_ticks.append(row)


func _hurt(ticks: Array) -> bool:
	for row: PackedFloat64Array in ticks:
		for i in range(8, row.size(), FIELDS.size()):
			if row[i] > 0.0 and row[i] < 100.0:
				return true
	return false


## The first tick, player and field two matches differ in, and by what; empty when they are the same.
func _differs(a: Array, b: Array) -> String:
	for t in mini(a.size(), b.size()):
		if a[t] == b[t]:
			continue
		var said := PackedStringArray()
		for i in a[t].size():
			if a[t][i] != b[t][i] and said.size() < 6:
				said.append("Bot%d %s %s, %s" % [i / FIELDS.size(), FIELDS[i % FIELDS.size()], a[t][i], b[t][i]])
		return "first at tick %d: %s" % [t, "; ".join(said)]
	return "" if a.size() == b.size() else "%d and %d ticks" % [a.size(), b.size()]
