extends RefCounted
## The quick-grenade key: the throwable comes out, is thrown, and the weapon from before comes back. Held, it cooks.
##
## Client only: it asks for slots and presses fire in the command, as a player would, so the server needs nothing new.

const Cook := preload("fc_grenade_cook.gd")

enum { IDLE, SELECT, THROW, BACK }

## Ticks to wait for the throwable to come up, or for the pin to come out, before giving up (about 2 s at 64 Hz).
const PATIENCE_TICKS := 128

var state := IDLE
## The slot to ask for this tick (0 for none) and whether fire is down, after [method step].
var slot := 0
var attack := false

## The slot the throw returns to, and the "last weapon" from before it, so the last-weapon key is not left on the grenade.
var back := 0
var keep_last := 0

var _ticks := 0
var _pinned := false


func active() -> bool:
	return state != IDLE


func cancel() -> void:
	slot = 0
	keep_last = 0
	cancel_after_asking()


## The key went down. Nothing without a throwable to throw, or while one is already on its way. [param last] is the slot
## held before, for a press with the grenade already in hand.
func press(arsenal: GSWeaponArsenal, last: int) -> void:
	if state != IDLE or arsenal == null:
		return
	var thrown := AwWeaponIds.thrown_slot()
	var carried := arsenal.slot_at(thrown)
	if carried == null or carried.def == null or (carried.def.uses_ammo() and not carried.def.infinite_reserve \
			and arsenal.ammo().count(carried.def.ammo_type) < carried.def.cost_per_use):
		return
	var held := arsenal.current_slot()
	back = last if held == thrown else held
	keep_last = 0 if held == thrown else last
	_ticks = 0
	_pinned = false
	state = SELECT


## Over the tick's command, after the player's own keys: writes the fire button and the slot while a throw is running.
func drive(fire: GSWeaponCommand, player, editing: bool, held: bool) -> void:
	if not active() or player == null:
		return
	# A slot the player asks for themselves ends the quick throw, unless the pin is already out. Asking for the throwable
	# is not a change of mind.
	if editing or (fire.slot > 0 and fire.slot != AwWeaponIds.thrown_slot() and Cook.pin_tick(player) < 0):
		cancel()
		return
	step(player, held)
	fire.set_button(GSWeaponCommand.BUTTON_ATTACK, attack)
	fire.slot = slot


## The "last weapon" once [param now] is in hand: a quick throw is not a switch of the player's, so it stays the one from
## before it.
func last_after(now: int, last: int) -> int:
	if keep_last <= 0 or now != back or last != AwWeaponIds.thrown_slot():
		return last
	var kept := keep_last
	keep_last = 0
	return kept


## One tick: [param held] is the key still down.
func step(player, held: bool) -> void:
	slot = 0
	attack = false
	var arsenal: GSWeaponArsenal = player.arsenal
	if state == IDLE:
		return
	if arsenal == null or not player.is_alive():
		cancel()
		return
	var thrown := AwWeaponIds.thrown_slot()
	_ticks += 1
	if state == SELECT:
		if arsenal.current_slot() == thrown and not arsenal.is_switching():
			state = THROW
			_ticks = 0
		else:
			slot = thrown
	if state == THROW:
		if Cook.pin_tick(player) >= 0:
			_pinned = true
			attack = held
		elif _pinned:
			state = BACK
			_ticks = 0
		else:
			# The charge starts on a press, so a press that came too soon is let go and made again.
			attack = _ticks % 2 == 1
	if state == BACK:
		var def := arsenal.current_def()
		if def != null and _ticks < maxi(1, arsenal.ticks_for(def, def.use_interval_ticks) >> 1):
			return
		# Asked every tick until it is in hand: one request the server never took left the throwable out.
		if back <= 0 or arsenal.slot_at(back) == null or arsenal.current_slot() == back or _ticks > PATIENCE_TICKS:
			cancel_after_asking()
		slot = back if state == BACK else 0
	elif _ticks > PATIENCE_TICKS and not _pinned:
		# Never came up, or never pulled (a sprint that blocks fire): put the weapon from before back.
		slot = back if back > 0 and arsenal.slot_at(back) != null else 0
		cancel_after_asking()


## Ends the run and leaves [member slot] to be read.
func cancel_after_asking() -> void:
	state = IDLE
	attack = false
