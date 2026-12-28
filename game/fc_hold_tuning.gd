extends RefCounted

## Hold offsets tuned in tools/hold_lab.sh, laid over the third-person carry styles and the weapon art. Applied when
## those are built, never per frame. See docs/anim-review.md.

const Data := preload("fc_hold_tuning_data.gd")
const Paths := preload("fc_paths.gd")
const DRESSER := &"fc_hold_tuning"


static func install() -> void:
	if not Data.ART.is_empty():
		AwWeaponArtTable.add_dresser(DRESSER, Callable(load(Paths.rebase("res://game/fc_hold_tuning.gd")), &"dress"))


static func dress(table: Dictionary) -> void:
	for id: String in Data.ART:
		var art: Variant = table.get(StringName(id))
		if art is AwWeaponVisual:
			_configure_fields(art as AwWeaponVisual, Data.ART[id])


## Lays the rows of one set ([param prefix] "" or "high:") over [param styles]. A tuned style is a copy: the two sets
## share some resources. Returns [param styles].
static func build_tuned_styles(styles: Dictionary, prefix: String) -> Dictionary:  # perf-lint: allow untyped_array typed by the caller with a script loaded by path
	for key: String in Data.STYLES:
		if key.begins_with("high:") != (prefix != ""):
			continue
		var kind := StringName(key.trim_prefix("high:"))
		var style: Resource = styles.get(kind)
		if style == null:
			continue
		style = style.duplicate()
		_configure_fields(style, Data.STYLES[key])
		styles[kind] = style
	return styles


static func _configure_fields(target: Resource, fields: Dictionary) -> void:
	for field: String in fields:
		var v: Array = fields[field]
		target.set(StringName(field), Vector3(float(v[0]), float(v[1]), float(v[2])))
