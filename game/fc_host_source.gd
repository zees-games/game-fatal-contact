extends GSConsoleRemote
## The solo server as a console source, with Tab for the arguments of `give` and `give_to`.
## [code]FcSimOwner[/code] sends the weapons and attachments among the names, as `w:` and `a:`.

var _weapons := PackedStringArray()
var _attachments := PackedStringArray()


func learn_words(words: PackedStringArray) -> void:
	var names_only := PackedStringArray()
	_weapons.clear()
	_attachments.clear()
	for word in words:
		if word.begins_with("w:"):
			_weapons.append(word.substr(2))
		elif word.begins_with("a:"):
			_attachments.append(word.substr(2))
		else:
			names_only.append(word)
	learn_names(names_only)


## Whole lines. A word nothing starts with offers the whole list, so Tab cycles through it.
func complete(partial: String, limit: int = 24) -> PackedStringArray:
	if not partial.contains(" "):
		return super(partial, limit)
	var words := partial.split(" ", false)
	var fresh := partial.ends_with(" ")
	var typed := "" if fresh else words[words.size() - 1]
	if not fresh:
		words.remove_at(words.size() - 1)
	if words.is_empty():
		return PackedStringArray()
	var weapon_at := -1
	match words[0].to_lower():
		"give":
			weapon_at = 1
		"give_to":
			weapon_at = 2
	if weapon_at < 0 or words.size() < weapon_at:
		return PackedStringArray()
	var list := _weapons if words.size() == weapon_at else _attachments
	var matching := PackedStringArray()
	for entry in list:
		if entry.to_lower().begins_with(typed.to_lower()):
			matching.append(entry)
	var head := " ".join(words)
	var out := PackedStringArray()
	for entry in (list if matching.is_empty() else matching):
		out.append(head + " " + entry)
		if out.size() >= limit:
			break
	return out
