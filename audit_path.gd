extends SceneTree
const PATHS := [
	[Vector2(12.6, 21.8), Vector2(12.6, 11.6), Vector2(8.8, 11.6), Vector2(-9.6, 11.6), Vector2(-11.0, 10.1)],
	[Vector2(10.5, 18.8), Vector2(10.5, 15.4), Vector2(-8.8, 15.4), Vector2(-8.8, 13.5), Vector2(8.8, 13.5), Vector2(8.8, 11.6)],
	[Vector2(-11.0, 8.3), Vector2(-9.4, 6.9), Vector2(0, 6.9)],
	[Vector2(12.9, -3.4), Vector2(19.4, -3.4), Vector2(20.8, 0.5), Vector2(20.8, 11.5), Vector2(20.8, 19.2)],
	[Vector2(-19.3, 7.6), Vector2(-12.0, 7.6)], [Vector2(19.3, 7.6), Vector2(12.0, 7.6)],
	[Vector2(-20, 22.6), Vector2(20, 22.6)],
]
func _init() -> void:
	var scene: PackedScene = load("res://main.tscn")
	var rn: Node = scene.instantiate()
	root.add_child(rn)
	await process_frame
	await process_frame
	var meshes: Array = []
	_collect(rn, meshes)
	var found := {}
	for m in meshes:
		var mi: MeshInstance3D = m
		var ab: AABB = mi.global_transform * mi.get_aabb()
		if ab.size.y < 0.15 or ab.size.x > 6.0 or ab.size.z > 6.0:
			continue
		var top := ab.position.y + ab.size.y
		var base := ab.position.y
		# obstacle = occupies walking band somewhere along path height
		for path in PATHS:
			for s in range(path.size() - 1):
				var a: Vector2 = path[s]
				var b: Vector2 = path[s + 1]
				var steps := int(a.distance_to(b) / 0.4)
				for k in steps + 1:
					var p: Vector2 = a.lerp(b, float(k) / maxf(1.0, float(steps)))
					var gy := 3.2 if (p.y < 9.0 and absf(p.x) < 13.0) else 0.0
					if base < gy + 0.25 or base > gy + 2.1:
						continue
					if p.x > ab.position.x - 0.45 and p.x < ab.position.x + ab.size.x + 0.45 and p.y > ab.position.z - 0.45 and p.y < ab.position.z + ab.size.z + 0.45:
						var key := "%s|%s" % [mi.global_position.round(), ab.size.round()]
						found[key] = [mi.global_position, ab.size, p]
	for k in found:
		var v: Array = found[k]
		print("PATH-OBSTACLE pos=%s size=%s near=%s" % [v[0], v[1], v[2]])
	print("TOTAL ", found.size())
	quit()
func _collect(n: Node, out: Array) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_collect(c, out)
