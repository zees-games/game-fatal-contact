extends "headless_presentation_ballot_and_criticals.gd"

const FcAnnouncer := preload("../game/fc_announcer.gd")

func _test_schema() -> void:
	_section("What a player may change, and what a server may cap")

	var s := FcPresentation.schema()
	_check(s.validate().ok, "the schema validates")
	_check(
		FcPresentation.settings_directory.begins_with("user://scratch/"),
		"this suite's settings are a scratch document, not the player's",
		FcPresentation.settings_directory
	)

	var clamped := s.keys_in_scope(GSSettingsDef.Scope.SERVER_CLAMPED)
	_check(clamped.has(&"field_of_view"), "a server may cap the field of view")
	_check(clamped.has(&"view_model"), "and force view models off")
	_check(
		not clamped.has(&"sensitivity") and not clamped.has(&"master_volume"),
		"and may not touch the sensitivity or the volume, which are a fingerprint"
	)

	var account := s.keys_in_scope(GSSettingsDef.Scope.ACCOUNT)
	_check(
		account.has(&"sensitivity") and account.has(&"crosshair"),
		"sensitivity and a crosshair follow the person, because they are about their hand"
	)

	_check(
		FcPresentation.sound_catalogue().validate().ok,
		"the sound catalogue validates with no audio files present at all"
	)
	_check(
		FcPresentation.fx_catalogue().validate().ok,
		"and so does the effect catalogue, which loads no scene to validate"
	)
	var stock_ok := true
	for sound: StringName in GSAudioWeaponStock.COUNTS:
		stock_ok = stock_ok and FcPresentation.sound_catalogue().find(GSAudioWeaponStock.id_of(sound)) != null
	_check(stock_ok, "the game's sound catalogue carries every stock weapon sound")
	_check_grenade_blasts()
	var stock_streams := true
	for sound in [AwWeaponSound.LIGHT, AwWeaponSound.SHOTGUN, AwWeaponSound.DRY, AwWeaponSound.EQUIP,
			AwWeaponSound.RELOAD_OUT, AwWeaponSound.RELOAD_SHELL, AwWeaponSound.SUPPRESSED]:
		var stock_stream := AwWeaponSound.stream(sound)
		stock_streams = stock_streams and stock_stream is AudioStreamOggVorbis and stock_stream.resource_path.begins_with(GSWeaponSound.DIR)
	_check(stock_streams, "weapon shots, dry, equip and reloads play the stock recordings, not the synth fallback")
	var stock_problems := GSWeaponSound.check_stock()
	_check(stock_problems.is_empty(), "every weapon class resolves a non-silent, unclipped stock voice (%s)" % ", ".join(stock_problems))
	_done()


func _test_ambience_is_quiet_and_obeys_settings() -> void:
	_section("The ambience is quiet by default, follows the map and obeys the settings")

	var p := _make()
	var a := p.ambient
	_check(a != null and a.has_moods() and a.ambient.mood_names().size() >= 8, "gs-audio's stock mood set loaded")
	if a == null or not a.has_moods():
		p.queue_free()
		_done()
		return
	a.ambient.set_process(false)
	_check(a.mood_for_map()["mood"] == &"open_air", "a map with nothing to go on gets the daytime breeze")
	p.on_map_changed(&"dm_atrium")
	_check(a.ambient.effective_mood() == &"industrial", "the built-in halls get the machinery mood")
	p.on_map_changed(&"surf_ski_2")
	_check(a.ambient.effective_mood() == &"open_air" and a.mood_for_map()["why"] == "name prefix", "a surf map is wind")
	p.on_map_changed(&"kz_cave")
	_check(a.ambient.effective_mood() == &"cave_tunnel", "a climb map is a cave")
	a.map_lookup = func(id: StringName) -> Variant: return {"meta": {"ambient": {"level": 1.6, "lively": true}}} if id == &"zz_doc" else null
	p.on_map_changed(&"zz_doc")
	_check(p.ambience != null and is_equal_approx(p.ambience._gain(), p.ambience.level * 1.6), "on_map_changed(id) alone reaches the bed with the map definition's ambient.level through the lookup")
	p.on_map_changed(&"zz_plain")
	_check(p.ambience != null and is_equal_approx(p.ambience._gain(), p.ambience.level), "and the next map without one is back at the quiet default")
	p.on_match_phase(false, false)
	# No wall under it here: placed as the effect itself, as a hole on a wall is.
	var _hole := p.fx.spawn(&"bullet_hole", Transform3D.IDENTITY)
	var held := p.fx.decal_count()
	p.on_match_phase(true, false)
	_check(held > 0 and p.fx.decal_count() == 0, "a round going live clears warmup's holes, as a map change does (%d to %d)" % [held, p.fx.decal_count()])
	_check(a.ambient.config.enabled and a.ambient.config.volume <= 0.35, "the level is quiet by default (%.2f)" % a.ambient.config.volume)
	_check(a.ambient.target_level() < 0.5, "and the layer's target level is under half (%.2f)" % a.ambient.target_level())

	var _r1 := p.settings.set_value(&"ambient_volume", 0.5)
	_check(is_equal_approx(a.ambient.config.volume, FcAmbience.LEVEL * 0.5), "the player's slider turns it down")
	var _r2 := p.settings.set_value(&"ambient", false)
	_check(not a.ambient.config.enabled, "the player's switch turns it off")
	var _r3 := p.settings.set_value(&"ambient", true)
	var _r4 := p.settings.set_value(&"master_volume", 0.0)
	_check(p.audio.mixer.master == 0.0 and a.ambient.bus == &"Ambience", "the master volume reaches it through the Ambience bus")
	_check(str(p.describe_lines()).contains("ambience"), "describe says what plays")

	p.queue_free()
	_done()


func _test_audio_is_a_firefight() -> void:
	_section("A shot you cannot place is a shot you cannot answer")

	var p := _make()
	var sink := p.audio.sink as GSAudioSinkNull
	_check(sink != null, "a headless run gets the sink that cannot make a noise")
	if sink == null:
		p.queue_free()
		_done()
		return

	var cat := p.audio.catalogue
	var rifle := cat.find(&"fire_rifle")
	_check(rifle != null, "a rifle has a sound")
	_check(
		rifle.kind == GSAudioDef.Kind.POSITIONAL_3D,
		"and it is positional, which is the only thing audio adds that the HUD cannot"
	)
	_check(rifle.max_distance > 0.0, "with a cull distance rather than an attenuation curve alone")
	var theirs := GSAudioShotStock.shot(&"rifle")
	p._hush_others(theirs)
	_check(
		theirs.gain_db + p.audio.loudness_trim_db <= 0.0 and theirs.near_unit_size < 10.0 and theirs.max_distance <= 500.0,
		"other players' shots take no trim and fall off sooner than your own"
	)
	_check(
		cat.find(&"hit_marker").kind == GSAudioDef.Kind.FLAT,
		"while a hit marker is flat, because it is information about your own shot and "
		+ "would otherwise get quieter the further away you hit somebody"
	)

	_check_announcer(cat)

	p.audio.listener_position = Vector3.ZERO
	sink.forget()
	var muzzle := Transform3D.IDENTITY
	muzzle.origin = Vector3(2, 0, 0)
	# The layered player has its own suite; this section checks the plain fire_* fallback and its throttle.
	p.shots.rules.layers = false
	for _i in range(12):
		p.on_fired(&"rifle", muzzle, false)
	_check(
		sink.count_of(&"fire_rifle") == 3,
		"twelve rifles in one tick make three sounds (%d), because twelve identical "
		% sink.count_of(&"fire_rifle")
		+ "streams half a millisecond apart is one gunshot twelve times as loud"
	)

	sink.forget()
	var far := Transform3D.IDENTITY
	far.origin = Vector3(0, 0, 400)
	p.on_fired(&"rifle", far, false)
	_check(
		sink.count_of(&"fire_rifle") == 0,
		"and a shot four hundred metres away costs nothing at all"
	)

	# Every id has a noise, and every noise has an id: an id with no recipe stays silent for ever,
	# and a recipe naming no id reaches nothing; neither errors, so check both directions.
	var recipes := FcPresentation.sound_recipes()
	_check_recipes_cover_ids(cat, recipes)

	# The bank is what the real sink would be given. Baking it here is the only place a
	# headless run can tell "the game would make a noise" from "the game has a table".
	var bank := GSAudioSynth.bank(cat, recipes)
	_check(
		bank.has(&"fire_rifle") and bank.has(rifle.path),
		"the bank answers under both the id and the path the def names"
	)

	_check_recorded_sounds(cat, rifle, bank)

	_check_sliced_bank(cat, recipes, bank)
	_check_bake_order(cat, recipes)

	p.queue_free()
	_audio_firefight_rest()


func _test_gear_follows_the_weapon() -> void:
	_section("A walking body is heard carrying what it holds")
	var g := FcGame.new()
	g.is_authority = true
	g.headless = true
	g.register_service = false
	add_child(g)
	g.setup(FcMap.dm_box())
	var me: FcPlayer = g.add_player(6, "x").value
	var p := _make()
	p.bind_camera_motion(me)
	p.keep_walkers([me])
	p.keep_walkers([me])
	_check(p.steps.local_body == me, "the adopted player's gear is the local one")
	var classes := {AwWeaponIds.SLOT_MELEE: &"melee", AwWeaponIds.SLOT_SIDEARM: &"pistol", AwWeaponIds.SLOT_PRIMARY: &"rifle"}
	var seen := 0
	for slot: int in classes:
		for id: Variant in me.arsenal.catalogue.ids():
			var def := me.arsenal.catalogue.get_def(id)
			if def.slot != slot:
				continue
			var _g := me.arsenal.give(id)
			var _s := me.arsenal.equip(slot)
			var heard: StringName = p.steps._gear.get(me, &"")
			_check(me.arsenal.current_def() == def and heard == classes[slot],
				"holding %s is heard as %s (%s)" % [id, classes[slot], heard])
			seen += 1
			break
	_check(seen == classes.size(), "a weapon of every class was tried (%d)" % seen)
	me.mirrored = true
	me.mirror_weapon = &""
	_check(p.gear_of(me) == &"light", "empty hands and no kit are light")
	me.health.armour = 50.0
	me.health.armour_changed.emit(50.0)
	_check(p.steps._gear.get(me) == &"tactical", "armour is heard where the weapon does not say")
	for id: Variant in me.arsenal.catalogue.ids():
		if me.arsenal.catalogue.get_def(id).slot == AwWeaponIds.SLOT_SIDEARM:
			me.mirror_weapon = id
			break
	_check(p.steps._gear.get(me) == &"pistol", "a mirrored player is heard as the snapshot's weapon")
	p.queue_free()
	g.queue_free()
	_done()


func _check_recipes_cover_ids(cat: GSAudioCatalogue, recipes: Dictionary) -> void:
	var uncovered: Array[String] = []
	for id in cat.ids():
		# gs-audio's stock footsteps and beds are files the addon ships: no stand-in needed.
		# Nor are the ambience moods' files, which GSAmbience registers when a mood starts,
		# nor fc-weapons' own per-gun reports (aw_gun_*), recordings the pack ships.
		var sid := String(id)
		if not recipes.has(id) and not GSAudioStock.ids().has(id) and not sid.begins_with("shot_") and not sid.begins_with(GSAmbience.ID_PREFIX) \
				and not sid.begins_with(AwShotLayers.GUN_PREFIX):
			uncovered.append(String(id))
	_check(
		uncovered.is_empty(),
		"every id in the catalogue has a stand-in voice (missing: %s)" % str(uncovered)
	)

	var stray: Array[String] = []
	for id in recipes.keys():
		if cat.find(StringName(id)) == null:
			stray.append(String(id))
	_check(stray.is_empty(), "and no recipe names an id that is not there (%s)" % str(stray))


func _check_sliced_bank(cat: GSAudioCatalogue, recipes: Dictionary, bank: Dictionary) -> void:
	# Baked a few recipes a frame under the loading cover, never as one 0.7 s frame: the
	# sliced bank must hold exactly what the one-shot bank does, in many short calls.
	var sliced := {}
	var queue: Array = recipes.keys()
	var calls := 0
	var longest := 0
	var total := 0
	while not queue.is_empty() and calls < 10000:
		var t0 := Time.get_ticks_msec()
		FcPresentation.bake_into(sliced, cat, recipes, queue, 1)
		var took := Time.get_ticks_msec() - t0
		longest = maxi(longest, took)
		total += took
		calls += 1
	_check(sliced.keys().size() == bank.keys().size() and sliced.has(&"fire_rifle"),
		"the sound bank baked in slices holds what the one-shot bank does (%d of %d)" % [sliced.size(), bank.size()])
	# A slice is short in itself (under 250 ms) or small beside the whole bake (a scheduler stall on a loaded box
	# inflates one call, not the bake): what this guards is the one 0.7 s frame, where one call is the whole bake.
	_check(calls > 4 and (longest < 250 or longest * 4 < total),
		"and it took %d calls, none over 250 ms or a quarter of the bake (longest %d ms of %d)" % [calls, longest, total])


func _check_bake_order(cat: GSAudioCatalogue, recipes: Dictionary) -> void:
	# The cover waits only for the stand-ins that are heard: an id whose recorded files exist is played from them, so its
	# fallback recipe is queued first (bake_into consumes from the end, so it bakes last, after the cover).
	var order := FcPresentation.bake_order(cat, recipes)
	var ids: Array = order.ids
	var shadowed := int(order.shadowed)
	var misplaced: Array[String] = []
	for id: StringName in FcPresentation.RECORDED:
		var at := ids.find(id)
		if at < 0:
			at = ids.find(String(id))
		if at >= shadowed:
			misplaced.append(String(id))
	_check(ids.size() == recipes.size() and shadowed > 0 and misplaced.is_empty(),
		"the recipes behind a recorded file bake after the heard ones (%d of %d behind files; recorded ids not behind: %s)" % [shadowed, ids.size(), str(misplaced)])


func _check_recorded_sounds(cat: GSAudioCatalogue, rifle: GSAudioDef, bank: Dictionary) -> void:
	# Item 1722: every game sound was a synthesised stand-in because its file was looked for in a
	# res://audio nobody filled. They name the addons' recorded files now.
	var unrecorded: Array[String] = []
	for id: StringName in FcPresentation.RECORDED:
		var def := cat.find(id)
		if def == null:
			unrecorded.append(String(id))
			continue
		var files: Array[String] = [def.path]
		for v in def.variants:
			files.append(String(v))
		if def.path.begins_with(FcPresentation.SOUND_DIR) or (def.variants.size() < 2 and int(FcPresentation.RECORDED[id][2]) > 1):
			unrecorded.append(String(id))
			continue
		for f in files:
			if not ResourceLoader.exists(f):
				unrecorded.append(f)
	_check(unrecorded.is_empty() and rifle.variants.size() == 5,
		"the recorded sounds play the addons' files, several each where several are named (wrong: %s)" % str(unrecorded))
	var unfilled: Array[String] = []
	for id: StringName in cat.ids():
		if cat.find(id).path.begins_with(FcPresentation.SOUND_DIR):
			unfilled.append(String(id))
	_check(unfilled.is_empty(), "and no sound still looks in the empty res://audio (%s)" % str(unfilled))
	_check(
		(
			(bank[&"fire_rail"] as AudioStreamWAV).data
			!= (bank[&"fire_rifle"] as AudioStreamWAV).data
		),
		"and a rail is a different noise from a rifle, not a quieter one"
	)


func _audio_firefight_rest() -> void:
	_done()


func _test_effects_and_the_player_who_asked_for_none() -> void:
	_section("A damage tint a player asked not to see")

	var p := _make()
	p.fx.viewer_position = Vector3.ZERO

	p.fx.flash_colour.a = 0.0
	p.on_hurt(25.0)
	_check(p.fx.flash_colour.a > 0.0, "being hurt tints the screen")
	_check(
		p.fx.flash_colour.a <= 0.3,
		"not much -- a damage tint is the effect everybody sets to full strength because "
		+ "it is 'only a tint'"
	)

	p.settings.set_value(&"allow_flashes", false)
	p.fx.flash_colour.a = 0.0
	p.on_hurt(25.0)
	_check(
		is_equal_approx(p.fx.flash_colour.a, 0.0),
		"and a player who asked for no flashes gets none, however much damage they take"
	)
	p.settings.set_value(&"allow_flashes", true)

	# The grunt: scaled by the damage, and left to the death cry when the hit was lethal.
	var q := _make()
	var hurt_sink := q.audio.sink as GSAudioSinkNull
	hurt_sink.forget()
	q.on_hurt(5.0)
	q.on_hurt(60.0, true)
	var grunts := hurt_sink.count_of(&"hurt")
	_check(grunts == 1, "a lethal hit makes no hurt grunt (the death cry has it), a graze does (%d)" % grunts)
	hurt_sink.forget()

	# A low tier is MISSING the expensive effects rather than running all of them badly.
	# Halving a particle count on the effect that is killing the frame does not save it.
	p.settings.set_value(&"fx_quality", 0)
	var at := Transform3D.IDENTITY
	_check(
		p.fx.spawn(&"death_burst", at) == null,
		"at the lowest tier the expensive effect does not exist"
	)
	p.settings.set_value(&"fx_quality", 3)
	# This once asserted the refusal's reason was `missing`, because the scene
	# was not in the repository -- which made a check out of the bug. It is drawn now.
	var why := []
	p.fx.spawned.connect(func(_id: StringName, node: Node, reason: StringName) -> void:
		why.append(reason if node == null else &"drawn")
	)
	p.fx.spawn(&"death_burst", at)
	_check(
		why == [&"drawn"],
		"and at the highest it is drawn (%s)" % str(why)
	)

	_check_render_quality(p)

	p.queue_free()
	_done()


func _check_render_quality(p) -> void:
	# Texture detail and filtering reach the world's viewport through gs-fx's render quality,
	# which follows the presentation's settings only because the client hands them over.
	var screen := SubViewport.new()
	add_child(screen)
	var client := FcClient.new()
	client.presentation = p
	client.platform = GSGameClient.new()
	var quality: Node = load("res://addons/gs_fx/runtime/gs_fx_render_quality.gd").new()
	quality.set(&"viewport", screen)
	add_child(quality)
	client.platform.render_quality = quality
	client._follow_render_quality()
	p.settings.set_value(&"mip_bias", 1.0)
	p.settings.set_value(&"aniso", 8)
	_check(is_equal_approx(screen.texture_mipmap_bias, 1.0), "the menu's Texture detail reaches the viewport (%.2f)" % screen.texture_mipmap_bias)
	_check(screen.anisotropic_filtering_level == Viewport.ANISOTROPY_8X, "and so does its anisotropic filtering (%d)" % screen.anisotropic_filtering_level)
	p.settings.set_value(&"mip_bias", 0.0)
	p.settings.set_value(&"aniso", -1)
	for node: Node in [quality, screen, client.platform]:
		node.free()
	client.free()


## The footage showed a grenade's smoke and fire filling the screen opaque white: the quads are blended,
## so a few dozen of them at the camera sum to solid. They fade out by distance instead.
func _check_blast_clouds_fade_near_the_eye() -> void:
	var scene := load("res://scenes/fx/explosion.tscn") as PackedScene
	var blast := scene.instantiate()
	var bad: Array[String] = []
	for cloud: String in ["Fireball", "Smoke"]:
		var mesh := (blast.get_node(cloud) as CPUParticles3D).mesh
		var mat := mesh.surface_get_material(0) as BaseMaterial3D if mesh != null else null
		if mat == null or mat.distance_fade_mode == BaseMaterial3D.DISTANCE_FADE_DISABLED or mat.distance_fade_max_distance < 2.0:
			bad.append(cloud)
	blast.free()
	var cards := _blast_cards()
	_check(bad.is_empty() and cards.is_empty(),
			"the explosion's fire and smoke fade out near the camera (not: %s), and every bit fades too, its sparks thin streaks and its debris lit chunks, never flat cards or balls (not: %s)"
			% [", ".join(bad), ", ".join(cards)])


## The grenade launcher's judge saw a blast's sparks and debris as flat white, yellow and black squares:
## an unshaded mesh with no texture draws as one flat colour, a card. A glowing bit is a soft billboard;
## a solid bit is lit, so its faces differ. Counted inside the blast-cloud check, so the suite's total holds.
func _blast_cards() -> Array[String]:
	var bad: Array[String] = []
	for name: String in ["explosion", "backblast"]:
		var blast := (load("res://scenes/fx/%s.tscn" % name) as PackedScene).instantiate()
		for bit: Node in blast.get_children():
			var particles := bit as CPUParticles3D
			if particles == null or particles.mesh == null:
				continue
			var mat := particles.mesh.surface_get_material(0) as BaseMaterial3D
			if mat == null:
				bad.append("%s/%s (no material)" % [name, bit.name])
			elif mat.distance_fade_mode == BaseMaterial3D.DISTANCE_FADE_DISABLED or mat.distance_fade_max_distance < 1.5:
				bad.append("%s/%s (drawn solid against the eye: no distance fade)" % [name, bit.name])
			elif _is_streak(mat, particles):
				continue
			elif mat.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and bit.name == &"Sparks":
				bad.append("%s/%s (a round ball, not a streak)" % [name, bit.name])
			elif mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED \
					and (mat.albedo_texture == null or mat.billboard_mode == BaseMaterial3D.BILLBOARD_DISABLED):
				bad.append("%s/%s" % [name, bit.name])
			elif _is_disc_smoke(mat, particles):
				bad.append("%s/%s (smooth disc)" % [name, bit.name])
		blast.free()
	return bad


## A spark drawn as the thin line a moving ember leaves: additive, turned along its flight, under 2.5 cm wide and at
## least six times as long, so it is neither a card nor a ball.
func _is_streak(mat: BaseMaterial3D, particles: CPUParticles3D) -> bool:
	var line := particles.mesh as BoxMesh
	return line != null and mat.blend_mode == BaseMaterial3D.BLEND_MODE_ADD and particles.particle_flag_align_y \
			and maxf(line.size.x, line.size.z) <= 0.025 and line.size.y >= 6.0 * maxf(line.size.x, line.size.z)


## The launcher's judge saw its backblast as flat white round discs: a blended puff drawn with a smooth
## radial gradient has no edge breakup, and every puff at the same angle repeats the same circle.
## Smoke is a textured puff (not a generated gradient) spun to a random angle.
func _is_disc_smoke(mat: BaseMaterial3D, particles: CPUParticles3D) -> bool:
	if mat.blend_mode != BaseMaterial3D.BLEND_MODE_MIX or mat.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
		return false
	return mat.albedo_texture is GradientTexture2D or particles.angle_max - particles.angle_min < 90.0


## [b]Every effect this game names was refused once[/b], because `scenes/fx/` did not
## exist, and gs-fx logs a missing scene at DEBUG.
func _test_a_shot_is_drawn() -> void:
	_section("A shot is drawn: a flash at the gun, a spark and a hole where it stopped")
	var missing := FcPresentation.fx_catalogue().missing_scenes()
	_check(
		missing.is_empty(),
		"every scene the effect catalogue names is present (missing: %s)" % ", ".join(missing)
	)

	var p := _make()
	var drawn := {}
	p.fx.spawned.connect(func(id: StringName, node: Node, reason: StringName) -> void:
		drawn[id] = node if node != null else reason
	)

	var eye := Vector3(0.0, 1.6, 0.0)
	var aim := Vector3(1.0, 0.0, 0.2).normalized()
	var wall := eye + aim * 10.0
	await _walls_for_a_shot(wall, aim)
	_present(p, 0.016, eye, aim)
	p.on_used(_outcome(eye, aim, [wall]))

	var flash: Variant = drawn.get(&"muzzle_flash")
	_check(
		flash is Node3D and (flash as Node3D).is_inside_tree(),
		"firing draws a muzzle flash (%s)" % str(flash)
	)
	if flash is Node3D:
		var off: Vector3 = (flash as Node3D).global_position - eye
		_check(
			off.dot(aim) > 0.3 and off.dot(aim) < 1.0 and off.y < 0.0,
			"in front of the eye and below it, not around the camera (%s)" % str(off)
		)
		_check(
			(flash as Node).find_children("*", "CPUParticles3D").size() > 0,
			"and it is particles, not an empty node"
		)
	else:
		_check(false, "in front of the eye and below it, not around the camera")
		_check(false, "and it is particles, not an empty node")

	var spark: Variant = drawn.get(&"impact_spark")
	_check(
		spark is Node3D and (spark as Node3D).global_position.distance_to(wall) < 0.01,
		"the impact draws a spark where the shot stopped (%s)" % str(spark)
	)

	var hole: Variant = drawn.get(&"bullet_hole")
	_check(
		hole is Node3D and (hole as Node3D).global_position.distance_to(wall) < 0.01,
		"and a bullet hole (%s)" % str(hole)
	)
	_check(
		_projects_along(hole, aim),
		"whose decal projects along the shot, so it lands on the wall it hit"
	)

	# Straight up is parallel to the up vector `facing` hands `looking_at`: still the ceiling.
	drawn.clear()
	var up := Vector3.UP
	_present(p, 0.016, eye, up)
	p.on_used(_outcome(eye, up, [Vector3(0.0, 5.0, 0.0)]))
	_check(
		_projects_along(drawn.get(&"bullet_hole"), up),
		"and a shot straight up puts its hole on the ceiling (%s)" % str(drawn.get(&"bullet_hole"))
	)
	_check_backblast(p, drawn, eye, aim)
	drawn.clear()
	var dead := Transform3D.IDENTITY
	dead.origin = Vector3(3.0, 0.0, 0.0)
	_present(p, 0.016, eye, aim)
	p.on_died(dead)
	_check(drawn.get(&"death_burst") is Node3D, "and a death bursts (%s)" % str(drawn.get(&"death_burst")))
	var burst: Variant = drawn.get(&"death_burst")
	var chest: Vector3 = (burst as Node3D).global_position + Vector3(0.0, 1.2, 0.0) if burst is Node3D else eye
	_check(chest.distance_to(eye) > 1.0, "the burst is not in the dying player's own lens (%.2f m from the eye)" % chest.distance_to(eye))

	await _check_gore_toggle(p, eye, aim, dead, drawn)

	p.queue_free()
	_done()


func _test_blood() -> void:
	_section("Blood behind a body the server says was hit")
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40, 10, 0.5)
	shape.shape = box
	wall.add_child(shape)
	add_child(wall)
	wall.global_position = Vector3(0, 2, -4)
	var p := _make(false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var npc := GSEntity.make_id(GSEntity.KIND_NPC, 1)
	var eye := Vector3(0, 1.7, 8)
	var chest := Vector3(0, 1.2, -1)

	_check(p.blood != null and p.blood.decals.blood_count() == 0, "the presentation owns a blood layer, empty")
	_check(p.break_fx != null and p.break_fx.is_in_group(&"fc_break_fx"), "the presentation owns the break effects, found by the panes")
	p.on_body_hit(GSEntity.make_id(GSEntity.KIND_PROP, 3), chest, eye)
	_check(p.blood.decals.blood_count() == 0, "a prop bleeds nothing")
	p.on_body_hit(npc, chest, eye)
	_check(p.blood.decals.blood_count() == 1, "gore on: a hit body splatters the wall behind it (%d)" % p.blood.decals.blood_count())
	_present(p, 0.016, eye, Vector3.FORWARD)
	p.on_map_changed(&"dm_box")
	_check(p.blood.decals.blood_count() == 0, "a map change clears the blood")

	p.settings.set_value(&"gore", false)
	p.on_body_hit(npc, chest, eye)
	_check(p.blood.decals.blood_count() == 0, "gore off: a hit draws no blood")
	var saved := p.settings.flush()
	var p2 := _make(false)
	_check(saved.ok and not p2.settings.get_bool(&"gore", true), "gore off is persisted and read back")
	_check(not p2.blood.decals.config.gore, "and the next start's blood layer follows it")
	p2.settings.set_value(&"gore", true)
	var _flushed := p2.settings.flush()
	p2.queue_free()
	p.queue_free()
	wall.queue_free()
	_done()


## Each of the five thrown grenades is heard as its own recording on detonation, a launcher as the stock blast.
func _check_grenade_blasts() -> void:
	var catalogue := FcPresentation.sound_catalogue()
	if GSAddonApi.build_level("fc_weapons") < FcPresentation.GRENADE_BLAST_LEVEL:
		_check(FcPresentation.blast_sound_id(&"frag") == FcPresentation.EXPLOSION, "without fc_weapons level 26 a grenade keeps the stock blast")
		return
	var heard: Dictionary = {}
	for grenade: StringName in FcPresentation.GRENADE_BLASTS:
		var id := FcPresentation.blast_sound_id(grenade)
		var def := catalogue.find(id)
		var stream := AwGrenadeSound.stream(grenade, randi())
		_check(id != FcPresentation.EXPLOSION and def != null and stream != null, "%s has its own detonation sound (%s)" % [grenade, id])
		if def != null:
			_check(def.pick_path(0.0) == AwGrenadeSound.stream(grenade, 0).resource_path and ResourceLoader.exists(def.pick_path(0.99)), "%s's sound plays the pack's recordings" % grenade)
		heard[id] = true
	_check(heard.size() == FcPresentation.GRENADE_BLASTS.size(), "the five grenades have five different detonation sounds")
	_check(FcPresentation.blast_sound_id(&"rocket") == FcPresentation.EXPLOSION and FcPresentation.blast_sound_id(&"") == FcPresentation.EXPLOSION, "a rocket or an unnamed blast stays the stock explosion")


## The announcer: every line has a catalogue sound and a file, thresholds of 0 silence a line, lines queue and never overlap.
func _check_announcer(cat: GSAudioCatalogue) -> void:
	var files := true
	for line: StringName in FcAnnouncer.LINES:
		var def := cat.find(FcAnnouncer.sound_id(line))
		files = files and def != null and ResourceLoader.exists(def.path)
	_check(files, "every announcer line has a catalogue sound whose file exists")
	for id in [&"hit_marker", &"hit_head", &"hit_armor", &"kill_confirmed"]:
		var def := cat.find(id)
		_check(def != null and def.path.begins_with("res://assets/audio/"), "the %s sound is the generated low hit, not the old stock tick" % id)

	var a := FcAnnouncer.new()
	a.gap_sec = 0.5
	a.on_own_kill(0.0, 1, false, true)
	_check(a.next_line(0.0) == &"first_blood", "the first kill of a match says first blood")
	a.on_own_kill(1.0, 2, false, false)
	_check(a.next_line(1.0) == &"", "a second line waits while the first is still being said")
	a = FcAnnouncer.new()
	a.on_own_kill(0.0, 1, false, false)
	a.on_own_kill(1.0, 2, false, false)
	_check(a.next_line(1.0) == &"double_kill", "two kills inside four seconds are a double kill")
	a.on_own_kill(2.0, 3, false, false)
	_check(a.next_line(2.0) == &"", "the triple waits out the double (no overlap)")
	_check(a.next_line(1.0 + FcAnnouncer.LINE_SEC + a.gap_sec + 0.01) == &"multi_kill", "and plays once the double and its gap are done")
	a = FcAnnouncer.new()
	a.thresholds[&"killing_spree"] = 0
	a.on_own_kill(0.0, 5, false, false)
	_check(a.next_line(0.0) == &"", "a threshold of 0 turns a line off")
	a = FcAnnouncer.new()
	a.request(&"headshot", 0.0)
	a.request_cue(&"medal_long_shot", 0.0)
	_check(a.next_line(0.0) == &"headshot" and a.next_line(0.5) == &"" and a.next_line(2.5) == &"medal_long_shot" and FcAnnouncer.sound_id(&"medal_long_shot") == &"medal_long_shot", "a spoken medal waits for the line before it")
	a = FcAnnouncer.new()
	a.hold(0.0)
	a.request_cue(&"medal_revenge", 0.0)
	_check(a.next_line(0.5) == &"" and a.next_line(2.5) == &"medal_revenge", "a flag or point call holds the next line back")
	a = FcAnnouncer.new()
	a.on_own_kill(0.0, 5, true, false)
	_check(a.next_line(0.0) == &"killing_spree", "the fifth kill of a streak is a killing spree, outranking the headshot line")
	a.on_own_kill(100.0, 1, false, false)
	a.on_own_death()
	a.request(&"headshot", 200.0)
	_check(a.next_line(210.0) == &"", "a line that waited longer than the stale time is dropped, not said late")
	a = FcAnnouncer.new()
	a.on_own_kill(0.0, 1, false, false)
	a.on_phase(10.0, false, true, false, 1)
	_check(a.next_line(10.0) == &"flawless_victory", "a match won without dying says flawless victory")
	a = FcAnnouncer.new()
	a.on_phase(0.0, false, false, true)
	_check(a.next_line(0.0) == &"round_over", "a finished round says round over")
	a = FcAnnouncer.new()
	a.on_own_kill(0.0, 1, false, false)
	a.on_phase(10.0, false, true, true, 1)
	_check(a.next_line(10.0) == &"round_over", "the last round says round over first")
	_check(a.next_line(10.0 + FcAnnouncer.LINE_SEC + a.gap_sec + 0.01) == &"flawless_victory", "and flawless victory after it")
	a = FcAnnouncer.new()
	a.on_own_kill(0.0, 1, false, false)
	a.on_phase(10.0, false, true, false, -1)
	_check(a.next_line(10.0) == &"loser" and a.pending() == 0, "a lost match says loser, never flawless victory")
	_check_the_winning_team_is_no_loser()


## A networked client's own mode stays free-for-all: the result follows the server's, so a winner below the top of the board is no loser.
func _check_the_winning_team_is_no_loser() -> void:
	var client: Node = load("res://game/fc_client.gd").new()
	var game := FcGame.new()
	game.is_authority = false
	game.mode = FcMode.free_for_all()
	game.shown_mode = FcMode.team_deathmatch()
	game.match_node = GSMatch.new()
	game.match_node.scoreboard = GSScoreboard.new()
	var player := FcPlayer.new()
	player.player_id = 1
	game.replicated_teams[1] = 1
	var board := game.match_node.scoreboard
	board.join("1", "Me")
	board.join("2", "Mate").score = 500
	board.add_team_score(1, 10)
	board.add_team_score(2, 4)
	client.set(&"game", game)
	client.set(&"player", player)
	_check(client.call(&"_match_result") == 1, "my team won, so I won, though a team mate tops the board")
	board.add_team_score(2, 20)
	_check(client.call(&"_match_result") == -1, "my team lost, so I lost")
	player.free()
	game.match_node.free()
	game.free()
	client.free()


## A first-person launcher's muzzle is about 0.9 m out: its backblast starts behind the eye, out of the shooter's view.
func _check_backblast(p: Node, drawn: Dictionary, eye: Vector3, aim: Vector3) -> void:
	drawn.clear()
	var tube_mouth := eye + aim * 0.9 + Vector3(0.0, -0.12, 0.0)
	p.on_backblast(FcPresentation.facing(tube_mouth, aim))
	var blast: Variant = drawn.get(&"backblast")
	# Culled as behind the viewer is out of view too.
	var blast_off: float = ((blast as Node3D).global_position - eye).dot(aim) if blast is Node3D \
			else (-1.0 if blast == &"behind" else 1.0)
	_check(blast_off < 0.0, "a launcher's backblast starts out of the back of the tube, behind the shooter's eye (%.2f m along the aim)" % blast_off)
