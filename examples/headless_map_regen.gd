extends GSGameCheckSuite

const FcMapMechanics := preload("../maps/fc_map_mechanics.gd")
const FcMapPulses := preload("../game/fc_map_pulses.gd")

## The resupply lockers (`regenerate` volumes of a converted world) a map's mechanics read: a
## synthetic world with a blue and an open locker, the team mapping, and who stands inside.

const BRUSH := [[[-1.0, 0.0, 0.0, 63.37935], [1.0, 0.0, 0.0, -60.75045], [0.0, 0.0, 1.0, -40.7289],
		[0.0, 0.0, -1.0, 42.72915], [0.0, -1.0, 0.0, 39.08755], [0.0, 1.0, 0.0, -36.95395]]]


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _served(mech: FcMapMechanics, at: Vector3, team: int) -> bool:
	var pulses := FcMapPulses.new(true, FcMapMechanics.REGEN_INTERVAL)
	pulses.prepare(mech.regen, 0, 66)
	return pulses.at(1, team, at, 0.0, 1).size() == 1 and pulses.at(1, team, at, 0.0, 66).is_empty() \
			and pulses.at(1, team, at, 0.0, 67).size() == 1


func _run() -> void:
	print("map regen: lockers from a world manifest")
	var path := "user://regen_test"
	var blue := {"kind": "regenerate", "team": 3, "brushes": BRUSH}
	var other := {"kind": "regenerate", "team": 0, "brushes": [[[-1.0, 0.0, 0.0, 103.0], [1.0, 0.0, 0.0, -100.0], [0.0, 0.0, 1.0, -40.7289],
			[0.0, 0.0, -1.0, 42.72915], [0.0, -1.0, 0.0, 39.08755], [0.0, 1.0, 0.0, -36.95395]]]}
	var hurt := {"kind": "hurt", "brushes": BRUSH}
	var f := FileAccess.open(path + ".json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"volumes": [blue, other, hurt]}))
	f.close()
	var mech := FcMapMechanics.new()
	_check(mech.regen.is_empty() and mech.is_empty(), "no lockers before a world is read")
	mech.read_world("")
	mech.read_world("user://nonexistent")
	_check(mech.regen.is_empty(), "no world beside the map reads as no lockers")
	mech.read_world(path)
	_check(mech.regen.size() == 2 and not mech.is_empty(), "only regenerate volumes are kept", str(mech.regen.size()))
	_check(int(mech.regen[0].team) == 2 and int(mech.regen[1].team) == 0, "TeamNum 3 is blue (2), 0 serves both")
	var box: AABB = mech.regen[0].box
	var inside := box.get_center()
	inside.y = box.position.y
	_check(_served(mech, inside, 2), "blue stands in the blue locker")
	_check(not _served(mech, inside, 1), "red does not")
	_check(not _served(mech, inside + Vector3(0, 0, 20), 2), "outside serves nobody")
	var open_box: AABB = mech.regen[1].box
	var in_open := open_box.get_center()
	in_open.y = open_box.position.y
	_check(_served(mech, in_open, 1) and _served(mech, in_open, 2), "an open locker serves both sides")
	DirAccess.remove_absolute(path + ".json")
	var wet := FcMapMechanics.new()
	var sheet := {"min": [0, 0, 0], "max": [6692, 2300, 4400]}
	var rows: Array[Dictionary] = []
	for from: String in ["func_breakable", "func_button", "func_illusionary", "func_water_analog", "world"]:
		rows.append(sheet.merged({"from": from}))
	wet.read({"mechanics": {"water": rows}})
	_check(wet.water.size() == 3, "a solid brush in water paint (surf_legends' ramps) is not swum in; the other water stays", str(wet.water.size()))
	_report(9)
