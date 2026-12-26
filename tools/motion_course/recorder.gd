extends RefCounted
## Records bones frame by frame and writes motion.json. INTERFACE (lane C owns the body; tools/motion_record.gd has the working code).
## File: {"course_version": int, "clips": {segment name: {"bones": [..], "parents": [..], "from_art": bool,
##  "frames": [{"t": float, "root": [x,y,z,yaw], "speed": float, "air": bool, "q": [8 floats per bone: local, world], "p": [3 per bone]}]}}}

## Starts the clip named [param clip] on [param skeleton]; the frames that follow go into it.
func begin(_clip: String, _skeleton: Skeleton3D) -> void:
	pass

## One drawn frame of the current clip.
func sample(_t: float, _root: Transform3D, _speed: float, _airborne: bool) -> void:
	pass

## Writes every clip to [param path]; returns an Error.
func write(_path: String, _course_version: int) -> int:
	return ERR_UNAVAILABLE
