extends RefCounted
## The game's own version for the startup log; the footage's only version line was the natives' tag, which said "unknown".

const CONTENT_ID := "gamemann/game-fatal-contact"


## [code]game: gamemann/game-fatal-contact version=0.1.117[/code]: the version of the pack this process runs, read from the content
## index (the installer stamps it on the pack it mounts), else the project's `application/config/version`, else "unknown".
static func version_line() -> String:
	var version := ""
	for pack: Dictionary in GSContentIndex.shared().packs():
		if str(pack.get("content_id", "")) == CONTENT_ID:
			version = str(pack.get("version", ""))
	if version.is_empty():
		version = str(ProjectSettings.get_setting("application/config/version", ""))
	return "game: %s version=%s" % [CONTENT_ID, version if not version.is_empty() else "unknown"]
