extends RefCounted

## When a name tag and a health bar draw over another player: the pure rules, no nodes. A setting is a set of reasons to show: [constant ALL], [constant TEAM] (a team-mate), [constant HOVER] (the cursor is on the body) and [constant HURT] (hurt in the last few seconds).
## The player's choice (settings `name_tags`, `health_bars`) and the server's (`mp_nametags`, `mp_hpbars`, replicated in RULES as these masks) are both sets, and a tag draws only when BOTH allow it: the server's value is a ceiling the client can narrow and never widen.
## Written as a preset (`smart`) or a list (`team,hover`) in a setting, a cvar or a config.

const ALL := 1
const TEAM := 2
const HOVER := 4
const HURT := 8

## Preset -> mask. `smart` is the bar's default: team-mates always, anybody under the cursor or just hurt.
const PRESETS := {
	&"off": 0, &"always": ALL, &"team": TEAM, &"hover": HOVER, &"hurt": HURT,
	&"team_hover": TEAM | HOVER, &"smart": TEAM | HOVER | HURT,
}
const TOKENS := {
	"off": 0, "none": 0, "all": ALL, "always": ALL, "team": TEAM, "teammates": TEAM,
	"hover": HOVER, "cursor": HOVER, "aim": HOVER, "hurt": HURT, "smart": TEAM | HOVER | HURT,
}

## Farthest a body can be and still count as under the cursor, metres, unless the server's `mp_hover_range` says otherwise.
const MAX_RANGE := 80.0
## Half-width of the body the cursor must touch to count as over it, metres.
const BODY_RADIUS := 0.55

## The player's own picks, the server's ceilings, and who is looking. Written each frame by the client.
static var client_names: int = TEAM | HOVER
static var client_bars: int = TEAM | HOVER | HURT
static var server_names: int = ALL
static var server_bars: int = ALL
static var viewer_id: int = -1
static var viewer_team: int = -1  # -1: a free-for-all, nobody is a team-mate
## Bar colour: &"team" (red enemies, blue mates, however many sides) or &"health" (the old green-to-red by health).
static var bar_colour_mode: StringName = &"team"
## Size of the bar and name against the original, and the metres above the feet the tag floats at.
static var tag_scale: float = 0.9
## What size a tag may take ON SCREEN, as a multiple of the size it has at [constant REFERENCE_DISTANCE]: a tag in the world
## grows as you walk up to it (huge at arm's length) and shrinks to nothing far off. The world scale is eased so the picture stays
## between these two. 0 on either side leaves that side unlimited (the tag then follows perspective alone).
static var screen_scale_min: float = 0.6
static var screen_scale_max: float = 1.0
const REFERENCE_DISTANCE := 10.0
## The tallest a name plate may stand on screen, as a part of the screen's height, at a [member screen_scale_max] of 1. The scale above
## holds a tag by its distance alone; this holds the picture, so an aimed scope and a face at arm's length do not blow it up either.
const SCREEN_MAX := 0.035
## Of the tags that overlap on screen only the first is drawn (`cl_nametag_declutter`).
static var declutter: bool = true
static var tag_height: float = 1.62  # the avatar stands 1.37 m (72 units): the tag floats about 0.25 m over the head
## The default enemy tag colour: a full, saturated red; gs-ui fills the enemy's name plate with it under white text.
const ENEMY_COLOUR := Color(0.92, 0.02, 0.02)
## The player's choices for [member enemy_colour] (setting `enemy_tag_colour`; `dark_red` keeps its id so saved settings carry over,
## and is the full red now): a lighter red and an orange for red-green colour blindness.
const ENEMY_COLOURS := {&"dark_red": ENEMY_COLOUR, &"red": Color(1.0, 0.22, 0.18), &"orange": Color(1.0, 0.55, 0.1)}
static var enemy_colour: Color = ENEMY_COLOUR
static func enemy_colour_named(choice: String) -> Color:
	return ENEMY_COLOURS.get(StringName(choice), ENEMY_COLOUR)


const FRIEND_COLOUR := Color(0.20, 0.66, 1.0)
## The team-mate highlight (a glow round the body) and whether it, the team-mate's name and bar show through walls: the player's
## settings `teammate_highlight` / `teammate_through_walls`, and the server's ceilings (`mp_teammate_highlight`, `mp_teammate_through_walls`).
static var client_highlight: bool = true
static var client_through_walls: bool = true
static var server_highlight: bool = true
static var server_through_walls: bool = true
## The faintest the distance fade takes a team-mate's tag that shows through walls: they can be found anywhere on the map.
const WALLS_OPACITY_FLOOR := 0.65
static var occluder_mask: int = 0  # physics layers that hide a body from the cursor; 0 skips the test

## The server's look of the tags (cvars `mp_enemy_*`, `mp_hover_*`, `mp_team_*`, `mp_show_team_names`, `mp_tag_fade_*`; RULES): synced each frame
## with the masks above. An ENEMY's bar and name are their own modes: 0 never, 1 only while the cursor is on them (then it lingers
## [member hover_hold] seconds and fades over [member hover_fade]), 2 always. The defaults show an enemy's name on hover and no bar.
static var enemy_bar_mode: int = 0
static var enemy_name_mode: int = 1
static var hover_range: float = MAX_RANGE  # metres; 0 = unlimited
static var hover_hold: float = 0.35
static var hover_fade: float = 0.25
## A team-mate's tag hangs [member team_offset_y] metres from the head anchor ([member tag_height]; negative = lower), its bar is
## [member team_bar_width] by [member team_bar_height] metres, styled 0 classic gloss or 1 modern flat, and wears the name when [member show_team_names].
static var team_offset_y: float = -0.1
static var team_bar_width: float = 0.9
static var team_bar_height: float = 0.11
static var team_bar_style: int = 1
static var show_team_names: bool = true
## Tags fade out between these distances (metres) from the eye; [member fade_end] 0 turns the fade off.
static var fade_start: float = 25.0
static var fade_end: float = 60.0


## The world scale a tag of [param base] gets at [param distance] metres from the eye, so that its size on screen stays within
## [member screen_scale_min] and [member screen_scale_max] times its size at [constant REFERENCE_DISTANCE]. On screen a tag is
## `scale / distance`, so the multiple it would have is `REFERENCE_DISTANCE / distance`; outside the limits it is held at the limit.
static func distance_scale(base: float, distance: float) -> float:
	if distance <= 0.001:
		return base
	var multiple := REFERENCE_DISTANCE / distance
	var held := multiple
	if screen_scale_max > 0.0:
		held = minf(held, screen_scale_max)
	if screen_scale_min > 0.0:
		held = maxf(held, screen_scale_min)
	return base * held / multiple


## The cap gs-ui's [code]GSHealthTag.screen_max[/code] gets: it grows with a largest size the player set above 1, and 0 (no limit) lifts it.
static func screen_max() -> float:
	return SCREEN_MAX * maxf(screen_scale_max, 1.0) if screen_scale_max > 0.0 else 0.0


## Whether an enemy's tag part set to [param mode] (0 never, 1 on hover, 2 always) draws when the cursor is [param hovered].
static func enemy_shows(mode: int, hovered: bool) -> bool:
	return mode >= 2 or (mode == 1 and hovered)


## Whether the player's own mask lets enemies be seen at all (a team-only or off mask narrows them away).
static func client_allows_enemy(mask: int) -> bool:
	return (mask & (ALL | HOVER | HURT)) != 0


## Opacity of a hover reveal [param age] seconds after the cursor left: 1 for [member hover_hold], then down to 0 over [member hover_fade].
static func hover_opacity(age: float) -> float:
	if age <= hover_hold:
		return 1.0
	if hover_fade <= 0.0 or age >= hover_hold + hover_fade:
		return 0.0
	return 1.0 - (age - hover_hold) / hover_fade


## Opacity of a tag [param distance] metres from the eye: 1 up to [member fade_start], 0 from [member fade_end], smooth between (no fade when [member fade_end] is 0).
static func distance_opacity(distance: float) -> float:
	if fade_end <= 0.0 or distance <= fade_start:
		return 1.0
	if distance >= fade_end:
		return 0.0
	var t := (distance - fade_start) / (fade_end - fade_start)
	return 1.0 - t * t * (3.0 - 2.0 * t)


## A mask from [param text] (a preset or tokens split on , + | space _), or -1 when anything in it is unknown.
static func parse(text: String) -> int:
	var clean := text.strip_edges().to_lower()
	if clean == "":
		return -1
	if PRESETS.has(StringName(clean)):
		return PRESETS[StringName(clean)]
	var mask := 0
	for token in clean.replace("+", ",").replace("|", ",").replace(" ", ",").replace("_", ",").split(",", false):
		if not TOKENS.has(token):
			return -1
		mask |= int(TOKENS[token])
	return mask


## [param mask] as a cvar echoes it.
static func describe(mask: int) -> String:
	if mask == 0:
		return "off"
	if mask & ALL:
		return "always"
	var parts: PackedStringArray = []
	for part: String in ["team", "hover", "hurt"]:
		if mask & int(TOKENS[part]):
			parts.append(part)
	return ",".join(parts)


## Whether [param mask] admits somebody who is (or is not) a team-mate, under the cursor, recently hurt.
static func admits(mask: int, is_team: bool, hovered: bool, hurt: bool) -> bool:
	return (mask & ALL) != 0 or (is_team and (mask & TEAM) != 0) \
		or (hovered and (mask & HOVER) != 0) or (hurt and (mask & HURT) != 0)


## Whether a tag draws, given the player's mask and the server's.
static func shows(client: int, server: int, is_team: bool, hovered: bool, hurt: bool) -> bool:
	return admits(client, is_team, hovered, hurt) and admits(server, is_team, hovered, hurt)


## The colour of a tag: red for an enemy (of any side, so it never reads as a friend), blue for a team-mate.
static func bar_tone(friend: bool) -> Color:
	return FRIEND_COLOUR if friend else enemy_colour


## Whether either mask needs the cursor test at all (it costs a ray).
static func needs_hover(a: int, b: int) -> bool:
	return ((a | b) & HOVER) != 0 and ((a & b) & ALL) == 0


## Whether somebody with [param other_id] on [param other_team] is a team-mate of the viewer.
static func is_teammate(other_id: int, other_team: int) -> bool:
	return viewer_team > 0 and other_id != viewer_id and other_team == viewer_team


static func highlight_on() -> bool:
	return client_highlight and server_highlight


static func through_walls_on() -> bool:
	return client_through_walls and server_through_walls


## Whether the ray [param from] along [param dir] (unit) passes within [constant BODY_RADIUS] of the upright
## body standing at [param feet] and [param height] tall, in front of the eye and within [param max_range] (0 = unlimited).
static func ray_hits_body(from: Vector3, dir: Vector3, feet: Vector3, height: float, max_range: float = MAX_RANGE) -> bool:
	# Closest points of a ray and a vertical segment: solve for the segment's parameter, clamp, then the ray's.
	var w := from - feet
	var denom := height * (dir.y * dir.y - 1.0)
	var s := 0.5 if absf(denom) < 0.0001 else (dir.y * dir.dot(w) - w.y) / denom
	s = clampf(s, 0.0, 1.0)
	var on_segment := feet + Vector3(0.0, height * s, 0.0)
	var t := dir.dot(on_segment - from)
	if t <= 0.0 or (max_range > 0.0 and t > max_range):
		return false
	return (from + dir * t).distance_to(on_segment) <= BODY_RADIUS


## The tags' and the team highlight's player settings, declared into the presentation schema.
static func declare_settings(s: GSSettingsSchema) -> void:
	s.add(GSSettingsDef.boolean(&"teammate_highlight", true, &"video").with_description("A soft glow round your team-mates. A server may turn it off (mp_teammate_highlight)."))
	s.add(GSSettingsDef.boolean(&"teammate_through_walls", true, &"video").with_description("See your team-mates' highlight and name through walls. A server may turn it off (mp_teammate_through_walls)."))
	s.add(GSSettingsDef.number(&"nametag_min_scale", screen_scale_min, 0.0, 10.0, &"video").with_description("Smallest a name tag may look on screen, against its size 10 m away. Far tags stop shrinking here. 0 is no limit."))
	s.add(GSSettingsDef.number(&"nametag_max_scale", screen_scale_max, 0.0, 10.0, &"video").with_description("Largest a name tag may look on screen, against its size 10 m away. Close tags stop growing here. 0 is no limit."))
	s.add(GSSettingsDef.choice(&"name_tags", &"team_hover", [&"always", &"team", &"team_hover", &"hover", &"off"], &"video").with_description("Names over other players' heads: everybody, team-mates, team-mates and whoever your cursor is on, only the cursor, or none. A server may allow fewer (mp_nametags)."))
	s.add(GSSettingsDef.choice(&"health_bar_colour", &"team", [&"team", &"health"], &"video").with_description("Health bar colour: team colours (enemies red, team-mates blue, a side's own colour with more than two sides) or by how much health is left."))
	s.add(GSSettingsDef.choice(&"enemy_tag_colour", &"dark_red", [&"dark_red", &"red", &"orange"], &"video").with_description("Colour of an enemy's name tag and health bar: full red (the default), a lighter red, or orange (easier with red-green colour blindness)."))
	s.add(GSSettingsDef.choice(&"health_bars", &"smart", [&"always", &"smart", &"team", &"team_hover", &"hover", &"off"], &"video").with_description("Health bars over other players: smart is team-mates, whoever your cursor is on and anybody just hurt. A server may allow fewer (mp_hpbars)."))
