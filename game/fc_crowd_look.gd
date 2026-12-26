extends RefCounted

## One gs-sim call over every player's own objects ([code]GSSimCrowdLook[/code], API 109) for what a client asks of all of
## them again and again. [method FcHurtVoices.look] and the loop in [method figures] are the specification, and run
## where the library has no such class.

const FcPlayer := preload("fc_player.gd")
const CLASS := &"GSSimCrowdLook"
## The answers' layout level this file is written for, and the values a drop takes.
const API := 1
const STRIDE := 4

## Off for a suite that compares the two: [method make] then answers null.
static var enabled := true


## A new watch, or null: then the script looks.
static func make() -> RefCounted:
	if not enabled or not ClassDB.class_exists(CLASS) or ClassDB.class_get_integer_constant(CLASS, &"API") != API:
		return null
	return ClassDB.instantiate(CLASS) as RefCounted


## The drawn figure of each of [param players] but [param but] (null: of all), by [param watch] from [method make] or, null, the script.
# native-twin: GSSimCrowdLook.figures
static func figures(watch: RefCounted, players: Array, but: Object) -> Array:
	if watch != null:
		return watch.call(&"figures", players, but)
	var out: Array = []
	for other: FcPlayer in players:
		if other != null and other != but and other.body_mesh != null:
			out.append(other.body_mesh)
	return out
