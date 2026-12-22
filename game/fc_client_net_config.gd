extends RefCounted

const FcFrameProbe := preload("fc_frame_probe.gd")
const FcGame := preload("fc_game.gd")
const FcPlayerNet := preload("fc_player_net.gd")
const FcNetStateMirror := preload("fc_net_state_mirror.gd")


## The client's netcode settings: the server's rates, prediction on, rewinding left to the server.
static func make(tick_rate: int) -> GSNetConfig:
	var config := GSNetConfig.new()
	config.tick_rate = tick_rate
	config.snapshot_rate = FcGame.snapshot_rate_for(tick_rate)
	config.interpolation_buffer = FcGame.client_interp_buffer(config.snapshot_rate)
	config.enable_prediction = true
	config.enable_lag_compensation = false  # rewinding is a server's job
	config.max_entities_per_snapshot = 0
	# From the game: a quantised position decoded against the wrong range is a different position.
	config.world_extent = FcGame.NET_WORLD_EXTENT
	# A shorter ease back onto the blend the server rewinds to (FcGame.CLIENT_RESUME_EASE_SEC).
	config.resume_ease_sec = FcGame.CLIENT_RESUME_EASE_SEC
	config.native = false  # a client sends no snapshots: never look for gs-net's library
	# By name, as a pack runs on whatever gs-net its shell carries (docs/netcode.md, "A frame's cost").
	if &"reconcile_once_per_frame" in config:
		config.set(&"reconcile_once_per_frame", FcFrameProbe.launch_value("cl_reconcile_per_snapshot") != "1")
	# And no replay when the snapshot matches the prediction; `cl_replay_always 1` replays every one.
	if &"skip_matching_replays" in config:
		config.set(&"skip_matching_replays", FcFrameProbe.launch_value("cl_replay_always") != "1")
	# And no rewrite of a remote whose drawn values match last frame's (standing still); `cl_interp_always 1` writes every frame.
	if &"skip_settled_interp" in config:
		config.set(&"skip_settled_interp", FcFrameProbe.launch_value("cl_interp_always") != "1")
	# And remote samples kept only in gs-sim's interpolator, fed straight from the native snapshot decode (no GDScript track per
	# entity); every FC read goes through GSNetInterpolator.track_samples. `cl_interp_script_tracks 1` keeps the GDScript tracks.
	if &"sim_interp_tracks_only" in config:
		config.set(&"sim_interp_tracks_only", FcFrameProbe.launch_value("cl_interp_script_tracks") != "1")
	# And the draw without asking each player's scripts what they interpolate every frame; the lag pass then reads the drawn feet
	# from the library (FcNetBridge). `cl_interp_lean 0` asks every frame.
	if &"lean_interp" in config:
		config.set(&"lean_interp", FcFrameProbe.launch_value("cl_interp_lean") != "0")
	# And each predicted tick and every reconcile run in gs-sim (gs-net API 38). `cl_native_predict 0` keeps gs-net's script predictor.
	if &"native_predict" in config:
		config.set(&"native_predict", FcFrameProbe.launch_value("cl_native_predict") != "0")
	FcPlayerNet.tune_teleport(config)
	FcNetStateMirror.adopt(config, FcPlayerNet.native_snapshot)
	# And each remote player's per-frame copy onto its node done inside gs-sim's one interpolator call
	# (FcPlayerNet.native_present); `cl_present_script 1` keeps the script copy per player.
	FcPlayerNet.native_present = FcFrameProbe.launch_value("cl_present_script") != "1"
	return config
