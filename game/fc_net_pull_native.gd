extends RefCounted
## The wire widths a player's sub-quantum hold compares through, kept per FcPlayerNet: gs-sim's [code]GSSimOwnPull[/code] and
## [code]GSSimNetPullRoster[/code] read them here. Takes the net as an Object because a typed reference back would make the two
## scripts a compile cycle.

## [code][max_speed, velocity_bits, yaw_bits, pitch_bits][/code] built for [member _wire_config] (gs-net binds a
## declaration's config after [method FcPlayerNet._register_net_vars]); empty when nothing can be held.
var _wire := PackedFloat64Array()
var _wire_config: Object = null
var _wire_built := false


## Forgets the built widths, for a declaration changed in place.
func invalidate() -> void:
	_wire_built = false


## The widths the sub-quantum hold compares through: a missing declaration is width 0 (never held);
## a velocity gs-net quantises some other way, or a width past 62 bits, is empty (nothing is held).
# hot-script: rules runs once per player or piece. Per-tick work here: WRITE IT IN RUST.
func _wire_for(net: Object) -> PackedFloat64Array:
	var velocity_var: GSNetVar = net._velocity_var
	var yaw_var: GSNetVar = net._yaw_var
	var pitch_var: GSNetVar = net._pitch_var
	var config: Object = velocity_var._config if velocity_var != null else null
	if _wire_built and config == _wire_config:
		return _wire
	_wire_built = true
	_wire_config = config
	_wire = PackedFloat64Array()
	var speed := 0.0
	var velocity_bits := 0
	if velocity_var != null:
		speed = velocity_var._max_speed()
		velocity_bits = velocity_var._velocity_bits()
		if not (speed > 0.0 and velocity_bits >= 1 and velocity_bits <= 62):
			return _wire
	var yaw_bits := yaw_var.bit_width if yaw_var != null else 0
	var pitch_bits := pitch_var.bit_width if pitch_var != null else 0
	if yaw_bits > 62 or pitch_bits > 62:
		return _wire
	_wire = PackedFloat64Array([speed, velocity_bits, yaw_bits, pitch_bits])
	return _wire
