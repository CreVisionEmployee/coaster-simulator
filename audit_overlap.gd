extends SceneTree
func _init() -> void:
	var scene: PackedScene = load("res://main.tscn")
	var root_node: Node = scene.instantiate()
	root.add_child(root_node)
	await process_frame
	await process_frame
	var meshes: Array = []
	_collect(root_node, meshes)
	print("MESHES ", meshes.size())
	var hits: Array = []
	for i in meshes.size():
		var a: MeshInstance3D = meshes[i]
		var ab: AABB = a.global_transform * a.get_aabb()
		if ab.size.y < 0.05 or ab.size.x > 8.0 or ab.size.z > 8.0 or a.global_position.y > 12.0 or absf(a.global_position.x) > 40.0 or a.global_position.z < -20.0 or a.global_position.z > 30.0:
			continue
		for j in range(i + 1, meshes.size()):
			var b: MeshInstance3D = meshes[j]
			if a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			var bb: AABB = b.global_transform * b.get_aabb()
			if bb.size.y < 0.05 or bb.size.x > 8.0 or bb.size.z > 8.0 or b.global_position.y > 12.0 or absf(b.global_position.x) > 40.0 or b.global_position.z < -20.0 or b.global_position.z > 30.0:
				continue
			var inter := ab.intersection(bb)
			if inter.size.x > 0.25 and inter.size.y > 0.25 and inter.size.z > 0.25:
				hits.append([inter.size.length(), a.global_position, ab.size, b.global_position, bb.size])
	hits.sort_custom(func(x, y): return x[0] > y[0])
	for h in hits.slice(0, 80):
		print("OVERLAP %.2f A pos=%s size=%s | B pos=%s size=%s" % [h[0], h[1], h[2], h[3], h[4]])
	print("TOTAL ", hits.size())
	quit()
func _collect(n: Node, out: Array) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_collect(c, out)
