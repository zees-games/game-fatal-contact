extends RefCounted
## The attachments studio's 4x MSAA port follows the screen only while the menu is on screen. Hidden, it is 1x1: a stretched
## container kept it at the full window size (2714x1192, MSAA colour and depth, on the order of 100 MB) for the whole match
## although the menu is rarely open.


static func follow(root: Control, box: SubViewportContainer, port: SubViewport) -> void:
	var live := root.is_visible_in_tree()
	box.stretch = live
	if not live:
		port.size = Vector2i(1, 1)
