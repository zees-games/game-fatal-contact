extends RefCounted
## headless_viewarms' measure of the drawn view model's size through a reload, split out for the file size gate.

const ArmsGate := preload("res://addons/gs_game/qa/gs_game_arms_gate.gd")


## The view model's size as real_match's arms gate signs it (gs-game GSGameArmsGate.signature over the view model and
## the arms), plus the largest mesh's path. The launcher's arms gate read +40% mesh_scale from its first draw on every
## reload frame (real_match 2026-12-15, frames 11-16 and 29 of 30): a check that measures the same thing in the lab.
static func drawn(client: Node) -> Dictionary:
	var nodes: Array[Node3D] = []
	for prop: StringName in GSGameRealMatch.VIEW_MODEL_PROPS:
		var n: Variant = client.get(prop)
		if n is Node3D and is_instance_valid(n) and (n as Node3D).is_visible_in_tree():
			nodes.append(n as Node3D)
	var sig := ArmsGate.signature(nodes)
	var most := 0.0
	sig["mesh"] = "-"
	for mi: MeshInstance3D in ArmsGate.meshes(nodes):
		var s := mi.global_transform.basis.get_scale() / ArmsGate.pull_share(mi)
		var size := (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
		if size > most:
			most = size
			sig["mesh"] = "%s (x%.2f)" % [String(nodes[0].get_path_to(mi)) if nodes[0].is_ancestor_of(mi) else String(mi.get_path()), size]
	return sig


## Keeps in [param grew] the largest relative change of any measure of [param now] from [param first].
static func drift(first: Dictionary, now: Dictionary, grew: Dictionary) -> void:
	grew.n += 1
	for k: String in first:
		if k == "mesh" or not now.has(k):
			continue
		var rel := (float(now[k]) - float(first[k])) / maxf(absf(float(first[k])), 0.001)
		if absf(rel) > absf(float(grew.drift)):
			grew.drift = rel
			grew.key = k
			grew.mesh = "%s (hip: %s)" % [now.mesh, first.mesh]


## The most a reload may change the drawn size (the arms gate's own limit).
static func max_drift() -> float:
	return ArmsGate.new().max_drift
