extends "../anim_review.gd"

## The motion course's weapons client: live.tscn run inside anim_review.gd's SceneTree, so live.gd samples the live
## client with that review's own _sample(). None of the lab itself runs. Started by live.sh for --weapons.


func _initialize() -> void:
	root.add_child((load("res://tools/motion_course/live.tscn") as PackedScene).instantiate())
