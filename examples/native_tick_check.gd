extends RefCounted
## Suites' check of gs-sim's server tick: its rows and events against the script's own values after every step
## ([member FcNativeTick.check_step]).

const FcContent := preload("../game/fc_content.gd")
const FcNativeTick := preload("../game/fc_native_tick.gd")
const FcPlayer := preload("../game/fc_player.gd")
const FcPlayerRow := preload("../game/fc_player_row.gd")

## The table's weapon column: `[rows compared, rows differing, rows holding a weapon]`.
static var weapon_rows := PackedInt64Array([0, 0, 0])
## The resident rows: `[rows compared, rows differing]`, and what the first differing row held.
static var state_rows := PackedInt64Array([0, 0])
static var state_diff := ""
## Events the native tick answered from `events()`.
static var native_events := 0


static func begin() -> void:
	weapon_rows = PackedInt64Array([0, 0, 0])
	state_rows = PackedInt64Array([0, 0])
	state_diff = ""
	native_events = 0
	FcNativeTick.check_step = check


static func end() -> void:
	FcNativeTick.check_step = Callable()


static func check(tick: FcNativeTick, roster: Array[FcPlayer]) -> void:
	_check_weapons(tick, roster)
	if tick._state_ok:
		_check_rows(tick, roster)
	if tick._native_derives:
		var ev: PackedInt64Array = tick.native.events()
		native_events += ev.size() / 4


## Suites only: the resident rows and what others sense from them, against the script's objects, value for value.
static func _check_rows(tick: FcNativeTick, roster: Array[FcPlayer]) -> void:
	var table: PackedFloat64Array = tick.native.table()
	var senses: PackedFloat64Array = tick.state.senses()
	var stride: int = ClassDB.class_get_integer_constant(FcNativeTick.CLASS, &"TABLE_STRIDE")
	var wide: int = ClassDB.class_get_integer_constant(FcPlayerRow.CLASS, &"SENSE_STRIDE")
	var aim := FcPlayerRow.CHEST * FcPlayer.stand_height() / 1.8
	for i in range(roster.size()):
		var p := roster[i]
		var alive := 1.0 if p.health.alive else 0.0
		var at := p.controller.state.position
		var want: Array[float] = [float(p.player_id), p.health.health, float(p.controller.motor.batch_slot), alive,
			float(p.player_id), alive, float(p.team), p.health.health / p.health.max_health, FcPlayer.eye_height(), aim]
		var have: Array[float] = []
		if table.size() == roster.size() * stride and senses.size() == roster.size() * wide:
			var t := i * stride
			var s := i * wide
			have = [table[t], table[t + 10], table[t + 12], float(int(table[t + 9]) & 1),
				senses[s], senses[s + 1], senses[s + 3], senses[s + 4], senses[s + 5], senses[s + 6]]
			# The motor row is the feet of a player who has one.
			if senses[s + 2] != 0.0 and alive != 0.0:
				want.append_array([at.x, at.y, at.z])
				have.append_array([senses[s + 7], senses[s + 8], senses[s + 9]])
		state_rows[0] += 1
		if have != want:
			state_rows[1] += 1
			if state_diff == "":
				state_diff = "tick %d player %d: native %s, script %s" % [FcNativeTick.steps, p.player_id, have, want]


## The last step's table rows against [method weapon_of] the [param roster] player in that row, into [member weapon_rows].
static func _check_weapons(tick: FcNativeTick, roster: Array[FcPlayer]) -> void:
	var table: PackedFloat64Array = tick.native.table()
	var stride: int = ClassDB.class_get_integer_constant(FcNativeTick.CLASS, &"TABLE_STRIDE")
	var n := mini(roster.size(), table.size() / stride)
	for i in range(n):
		var have := int(table[i * stride + 11])
		weapon_rows[0] += 1
		if have != weapon_of(roster[i]):
			weapon_rows[1] += 1
		if have > 0:
			weapon_rows[2] += 1


## The table's weapon column for [param p]: the weapon in hand as [method FcContent.weapon_index] (0 for none), what
## `net_weapon` carries.
static func weapon_of(p: FcPlayer) -> int:
	if p == null or p.arsenal == null:
		return 0
	var def := p.arsenal.current_def()
	return FcContent.weapon_index(def.id) if def != null else 0
