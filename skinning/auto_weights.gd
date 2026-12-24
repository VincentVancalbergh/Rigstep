class_name AutoWeights
extends RefCounted
## Proposes skin weights from the distance between vertices and bones, then
## smooths them along the edges of the mesh.
##
## Collect everything from the scene with [method add_bone] and
## [method add_mesh] first. [method solve] does not touch the scene, so it can
## run on a worker thread.

## Godot and glTF store four bones per vertex.
const INFLUENCES := 4
## Higher values make every bone keep more to its own part of the mesh.
const FALLOFF := 6.0
const SMOOTH_PASSES := 4
const MIN_WEIGHT := 0.02

## One entry per surface, in the order in which the meshes were added.
var surface_bones: Array[PackedInt32Array] = []
var surface_weights: Array[PackedFloat32Array] = []

var _bones: PackedInt32Array
var _starts: PackedVector3Array
var _ends: PackedVector3Array

var _surface_points: Array[PackedInt32Array] = []
var _surface_indices: Array[PackedInt32Array] = []
# Vertices at the same position share one point, so seams stay closed.
var _points: PackedVector3Array
var _point_ids := {}
var _neighbours: Array[Dictionary] = []


func add_bone(bone: int, start: Vector3, end: Vector3) -> void:
	_bones.append(bone)
	_starts.append(start)
	_ends.append(end)


func add_mesh(mesh: Mesh, transform: Transform3D) -> void:
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		_surface_points.append(_add_points(transform * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)))
		var indices := PackedInt32Array()
		if mesh.surface_get_primitive_type(surface) == Mesh.PRIMITIVE_TRIANGLES:
			if arrays[Mesh.ARRAY_INDEX] != null:
				indices = arrays[Mesh.ARRAY_INDEX]
			else:
				indices = PackedInt32Array(range(_surface_points[-1].size()))
		_surface_indices.append(indices)


func solve() -> void:
	_connect_points()
	var weights: Array[Dictionary] = []
	for point in _points:
		weights.append(_get_distance_weights(point))
	for i in SMOOTH_PASSES:
		weights = _smooth(weights)
	_write_surfaces(weights)


func _add_points(vertices: PackedVector3Array) -> PackedInt32Array:
	var ids := PackedInt32Array()
	for vertex in vertices:
		var id: int = _point_ids.get_or_add(vertex, _points.size())
		if id == _points.size():
			_points.append(vertex)
		ids.append(id)
	return ids


func _connect_points() -> void:
	_neighbours.resize(_points.size())
	for i in _points.size():
		_neighbours[i] = {}
	for surface in _surface_indices.size():
		var points := _surface_points[surface]
		var indices := _surface_indices[surface]
		for i in range(0, indices.size() - 2, 3):
			var a := points[indices[i]]
			var b := points[indices[i + 1]]
			var c := points[indices[i + 2]]
			_neighbours[a][b] = true
			_neighbours[a][c] = true
			_neighbours[b][a] = true
			_neighbours[b][c] = true
			_neighbours[c][a] = true
			_neighbours[c][b] = true


func _get_distance_weights(point: Vector3) -> Dictionary:
	var distances := PackedFloat32Array()
	var nearest := INF
	for i in _bones.size():
		var on_bone := Geometry3D.get_closest_point_to_segment(point, _starts[i], _ends[i])
		var distance := maxf(point.distance_to(on_bone), 0.00001)
		distances.append(distance)
		nearest = minf(nearest, distance)
	var weights := {}
	for i in _bones.size():
		var weight := pow(nearest / distances[i], FALLOFF)
		if weight > MIN_WEIGHT:
			weights[_bones[i]] = weight
	return _strongest(weights)


func _smooth(weights: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for i in weights.size():
		var neighbours := _neighbours[i]
		var mixed := weights[i].duplicate()
		if not neighbours.is_empty():
			var share := 1.0 / neighbours.size()
			for neighbour: int in neighbours:
				var other := weights[neighbour]
				for bone: int in other:
					mixed[bone] = mixed.get(bone, 0.0) + other[bone] * share
		result.append(_strongest(mixed))
	return result


# Keeps the strongest bones and makes their weights add up to one.
func _strongest(weights: Dictionary) -> Dictionary:
	while weights.size() > INFLUENCES:
		var weakest: int = weights.keys()[0]
		for bone: int in weights:
			if weights[bone] < weights[weakest]:
				weakest = bone
		weights.erase(weakest)
	var total := 0.0
	for bone: int in weights:
		total += weights[bone]
	for bone: int in weights:
		weights[bone] /= total
	return weights


func _write_surfaces(weights: Array[Dictionary]) -> void:
	for points in _surface_points:
		var bones := PackedInt32Array()
		var values := PackedFloat32Array()
		bones.resize(points.size() * INFLUENCES)
		values.resize(points.size() * INFLUENCES)
		for vertex in points.size():
			var slot := vertex * INFLUENCES
			var influences := weights[points[vertex]]
			for bone: int in influences:
				bones[slot] = bone
				values[slot] = influences[bone]
				slot += 1
		surface_bones.append(bones)
		surface_weights.append(values)
