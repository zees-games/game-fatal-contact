extends GSSimFcAnnouncer
## The arena announcer: which spoken line a kill, streak, round or match end earns, and when it may play. Pure logic with an
## injected clock; the presentation plays what [method next_line] returns. Each line has a threshold (0 = off); one line at a
## time with a gap after it, and a line older than [member stale_sec] is dropped. Recordings: tools/make_announcer.py.

## Line id -> [default threshold, priority (higher wins a tie)].
## Thresholds: kills inside the multi-kill window for the multi lines, the unbroken streak for the
## streak lines, 1 = on / 0 = off for the event lines.
const LINES := {
	&"monster_kill": [6, 90],
	&"ultra_kill": [5, 85],
	&"mega_kill": [4, 80],
	&"multi_kill": [3, 75],
	&"double_kill": [2, 70],
	&"godlike": [25, 100],
	&"unstoppable": [20, 98],
	&"dominating": [15, 96],
	&"rampage": [10, 94],
	&"killing_spree": [5, 92],
	&"first_blood": [1, 60],
	&"headshot": [1, 50],
	&"humiliation": [1, 55],
	&"flawless_victory": [1, 110],
	&"loser": [1, 110],
	&"prepare_to_fight": [1, 65],
	&"last_man_standing": [1, 105],
	&"round_over": [1, 112],
}
## Spoken medals with no line of their own -> priority. They queue here so one voice never talks
## over itself; their sound id is the medal's.
const CUES := {
	&"medal_revenge": 45, &"medal_shutdown": 44, &"medal_nemesis": 43,
	&"medal_no_scope": 42, &"medal_long_shot": 41, &"medal_point_blank": 40,
}
const MULTI_LINES: Array[StringName] = [&"double_kill", &"multi_kill", &"mega_kill", &"ultra_kill", &"monster_kill"]
const STREAK_LINES: Array[StringName] = [&"killing_spree", &"rampage", &"dominating", &"unstoppable", &"godlike"]
const SOUND_PREFIX := "announce_"
## What a spoken line takes to say, seconds; only a reverb tail runs past it.
const LINE_SEC := 1.6
## The lost-match line echoes away for longer than the others.
const LOSER_SEC := 3.0

## Seconds of silence after a line; 0 = lines may follow at once (they still never overlap).
var gap_sec := 0.35
## A queued line older than this is dropped; 0 = never dropped.
var stale_sec := 3.0
## Kills this close together chain into the multi-kill lines.
var multi_window_sec := 4.0
## Line id -> threshold; 0 = off. Missing ids use the default.
var thresholds: Dictionary = {}

var _busy_until := 0.0
var _queue: Array = []  # [line, priority, queued_at]
var _multi_count := 0
var _last_kill := -1000.0
var _kills := 0
var _deaths := 0


static func sound_id(line: StringName) -> StringName:
	return line if CUES.has(line) else StringName(SOUND_PREFIX + String(line))


func threshold(line: StringName) -> int:
	return int(thresholds.get(line, (LINES[line] as Array)[0]))


## The settings key of a line's threshold.
static func setting_key(line: StringName) -> StringName:
	return StringName("announce_" + String(line))


## Reads every line threshold, the gap and the stale time from [param settings] (a GSSettingsManager).
func apply_settings(settings: Object) -> void:
	for line: StringName in LINES:
		thresholds[line] = int(settings.call(&"get_value", setting_key(line)))
	gap_sec = float(settings.call(&"get_value", &"announce_gap"))
	stale_sec = float(settings.call(&"get_value", &"announce_stale"))
