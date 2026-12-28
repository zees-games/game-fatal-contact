extends "headless_figure_fit.gd"

## Where the drawn figure holds its gun during a reload, for every stock avatar and each carried gun, standing, crouched and walking: the firing hand at chest height, never up at the face (headless_figure_carry.gd run_reload_height). Its own suite because headless_figure_fit is twenty minutes.


func _run() -> void:
	print("arena: a reload is held at the chest")
	_build()
	var target: FcPlayer = _game.player_for(2)
	for key in AVATARS:
		_wear(target, key)
		if _check(target.figure != null, "%s has a figure" % key):
			print("  %s" % key)
			await FigureCarry.new(self).run_reload_height(target)
	# The launcher's own limits (bore, shoulder, spine, step) hold with the reload brought down.
	await FigureCarry.new(self).run_launcher(target)
	# Slashes, punches and throws as watchers see them: here rather than in the twenty-minute fit suite.
	await preload("headless_figure_strikes.gd").new(self).run(target)
	_report()
	get_tree().quit(0 if _failed == 0 else 1)
