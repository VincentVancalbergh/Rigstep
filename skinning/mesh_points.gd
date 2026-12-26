class_name MeshPoints
extends RefCounted
## The points of a model and the edges between them.
##
## Vertices at the same position share one point, so seams stay closed.

# How large triangles have to be for rays, and how large the whole model may get.
const RAY_TRIANGLE_SIZE := 10.0
const RAY_MODEL_SIZE := 10000.0

var points: PackedVector3Array
## The points that share an edge with each point.
var neighbours: Array[PackedInt32Array] = []
## Three points per triangle.
var triangles: PackedInt32Array
## For every surface, in the order in which the meshes were added: the point of
## every vertex.
var surface_points: Array[PackedInt32Array] = []

var _surface_indices: Array[PackedInt32Array] = []
var _point_ids := {}
var _connected := false


func add_mesh(mesh: Mesh, transform: Transform3D) -> void:
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		surface_points.append(_add_points(transform * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)))
		var indices := PackedInt32Array()
		if mesh.surface_get_primitive_type(surface) == Mesh.PRIMITIVE_TRIANGLES:
			if arrays[Mesh.ARRAY_INDEX] != null:
				indices = arrays[Mesh.ARRAY_INDEX]
			else:
				indices = PackedInt32Array(range(surface_points[-1].size()))
		_surface_indices.append(indices)


## Fills [member neighbours] and [member triangles]. Only the first call has
## work to do, and it does not touch the scene.
func connect_points() -> void:
	if _connected:
		return
	_connected = true
	neighbours.resize(points.size())
	for surface in _surface_indices.size():
		var ids := surface_points[surface]
		var indices := _surface_indices[surface]
		for i in range(0, indices.size() - 2, 3):
			var a := ids[indices[i]]
			var b := ids[indices[i + 1]]
			var c := ids[indices[i + 2]]
			if a == b or b == c or c == a:
				continue
			triangles.append(a)
			triangles.append(b)
			triangles.append(c)
			_connect_pair(a, b)
			_connect_pair(b, c)
			_connect_pair(c, a)


## How much to enlarge these triangles before sending rays at them. Godot's rays
## go straight through triangles that are smaller than a few millimetres.
static func get_ray_scale(faces: PackedVector3Array) -> float:
	if faces.is_empty():
		return 1.0
	var bounds := AABB(faces[0], Vector3.ZERO)
	var area := 0.0
	var count := 0
	var step := maxi(faces.size() / 3 / 5000, 1) * 3
	for i in range(0, faces.size(), step):
		bounds = bounds.expand(faces[i])
		area += (faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i]).length() / 2.0
		count += 1
	var largest := maxf(RAY_MODEL_SIZE / maxf(bounds.get_longest_axis_size(), 0.000001), 1.0)
	return clampf(RAY_TRIANGLE_SIZE / maxf(sqrt(area / count), 0.000001), 1.0, largest)


func _add_points(vertices: PackedVector3Array) -> PackedInt32Array:
	var ids := PackedInt32Array()
	for vertex in vertices:
		var id: int = _point_ids.get_or_add(vertex, points.size())
		if id == points.size():
			points.append(vertex)
		ids.append(id)
	return ids


func _connect_pair(a: int, b: int) -> void:
	if not neighbours[a].has(b):
		neighbours[a].append(b)
		neighbours[b].append(a)
