class_name PaintSurface
extends RefCounted
## Finds points on the model in its current pose, and the points around them.
##
## Distances are those of the model at rest, so a bent elbow does not change how
## far a brush reaches.

## The longest way along the edges, compared to a straight line. This keeps a
## brush on one finger from reaching the next one.
const MAX_DETOUR := 1.5
const POINTS_PER_TASK := 1000


## A place on the model.
class Spot:
	## Where it is while the model is at rest.
	var position: Vector3
	## The points around it, nearest first.
	var points: PackedInt32Array


## Set this when the pose or the weights change.
var outdated := true
## Where every point is in the current pose.
var posed_points: PackedVector3Array

var _mesh: MeshPoints
var _weights: PaintedWeights
var _rig: Rig
# Enlarged by _ray_scale.
var _triangles: TriangleMesh
var _ray_scale := 1.0
var _cells := {}
var _cell_size: float


func _init(weights: PaintedWeights, rig: Rig) -> void:
	_mesh = weights.mesh
	_weights = weights
	_rig = rig
	_mesh.connect_points()
	_fill_cells()


## Returns the first place that a ray hits, or null when it misses.
func pick(from: Vector3, direction: Vector3) -> Spot:
	_update()
	var hit := _triangles.intersect_ray(from * _ray_scale, direction)
	if hit.is_empty():
		return null
	var first: int = hit.face_index * 3
	var corners := _mesh.triangles.slice(first, first + 3)
	var parts := Geometry3D.get_triangle_barycentric_coords(hit.position / _ray_scale, posed_points[corners[0]], posed_points[corners[1]], posed_points[corners[2]])
	var spot := Spot.new()
	for i in 3:
		spot.position += _mesh.points[corners[i]] * parts[i]
	spot.points = _sort_by_distance(corners, spot.position)
	return spot


## The same place on the other side of the body, or null when the model has
## nothing there.
func mirror(spot: Spot, tolerance: float) -> Spot:
	var result := Spot.new()
	result.position = _rig.mirror_position(spot.position)
	var point := find_nearest(result.position, tolerance)
	if point < 0:
		return null
	result.points = [point]
	return result


## True when nothing lies between the camera and a point.
func is_in_sight(point: int, from: Vector3, tolerance: float) -> bool:
	_update()
	var to := posed_points[point]
	var hit := _triangles.intersect_ray(from * _ray_scale, from.direction_to(to))
	return hit.is_empty() or from.distance_to(hit.position / _ray_scale) > from.distance_to(to) - tolerance


## Follows the edges of the mesh from a spot, and returns the distance to every
## point in the radius. The nearest point is always there.
func spread(spot: Spot, radius: float) -> Dictionary:
	var distances := {}
	var lengths := {}
	var waiting := PackedInt32Array()
	for point in spot.points:
		var distance := _mesh.points[point].distance_to(spot.position)
		if waiting.is_empty() or distance <= radius:
			distances[point] = distance
			lengths[point] = distance
			waiting.append(point)
	var next := 0
	while next < waiting.size():
		var point := waiting[next]
		next += 1
		var position := _mesh.points[point]
		for other in _mesh.neighbours[point]:
			var length: float = lengths[point] + position.distance_to(_mesh.points[other])
			if length > radius * MAX_DETOUR or length >= lengths.get(other, INF):
				continue
			var distance := _mesh.points[other].distance_to(spot.position)
			if distance > radius:
				continue
			distances[other] = distance
			lengths[other] = length
			waiting.append(other)
	return distances


## True when the edges lead from one spot to another without a long way around.
func is_connected_to(from: Spot, to: Spot) -> bool:
	var reached := spread(from, from.position.distance_to(to.position) * MAX_DETOUR)
	# In a rough mesh, the next point is further away than the spot itself.
	for point in from.points:
		reached[point] = 0.0
		for other in _mesh.neighbours[point]:
			reached[other] = 0.0
	for point in to.points:
		if reached.has(point):
			return true
	return false


## Every point up to a number of edges away, with that number.
func get_hops(point: int, count: int) -> Dictionary:
	var hops := {point: 0}
	var edge := PackedInt32Array([point])
	for hop in range(1, count + 1):
		var next := PackedInt32Array()
		for from in edge:
			for other in _mesh.neighbours[from]:
				if not hops.has(other):
					hops[other] = hop
					next.append(other)
		edge = next
	return hops


## The nearest point of the model at rest, or -1 when there is none.
func find_nearest(position: Vector3, max_distance: float) -> int:
	var nearest := -1
	var shortest := max_distance
	var center := _get_cell(position)
	var steps := ceili(max_distance / _cell_size)
	for x in range(-steps, steps + 1):
		for y in range(-steps, steps + 1):
			for z in range(-steps, steps + 1):
				for point: int in _cells.get(center + Vector3i(x, y, z), []):
					var distance := position.distance_to(_mesh.points[point])
					if distance <= shortest:
						shortest = distance
						nearest = point
	return nearest


func _fill_cells() -> void:
	var bounds := AABB(_mesh.points[0], Vector3.ZERO)
	for point in _mesh.points:
		bounds = bounds.expand(point)
	_cell_size = maxf(bounds.get_longest_axis_size() / 64.0, 0.000001)
	for point in _mesh.points.size():
		_cells.get_or_add(_get_cell(_mesh.points[point]), []).append(point)


func _get_cell(position: Vector3) -> Vector3i:
	return Vector3i((position / _cell_size).floor())


func _sort_by_distance(points: PackedInt32Array, position: Vector3) -> PackedInt32Array:
	var sorted := Array(points)
	sorted.sort_custom(func(a: int, b: int) -> bool:
		return position.distance_squared_to(_mesh.points[a]) < position.distance_squared_to(_mesh.points[b]))
	return PackedInt32Array(sorted)


func _update() -> void:
	if not outdated:
		return
	outdated = false
	posed_points = _get_posed_points()
	var faces := PackedVector3Array()
	faces.resize(_mesh.triangles.size())
	for i in faces.size():
		faces[i] = posed_points[_mesh.triangles[i]]
	_triangles = TriangleMesh.new()
	_ray_scale = MeshPoints.get_ray_scale(faces)
	_triangles.create_from_faces(Transform3D(Basis.from_scale(Vector3.ONE * _ray_scale), Vector3.ZERO) * faces)


func _get_posed_points() -> PackedVector3Array:
	var moves: Array[Transform3D] = []
	var is_posed := false
	for bone in _rig.get_bone_count():
		moves.append(_rig.get_bone_global_pose(bone) * _rig.get_bone_global_rest(bone).affine_inverse())
		is_posed = is_posed or not moves[bone].is_equal_approx(Transform3D.IDENTITY)
	if not is_posed:
		return _mesh.points
	# Every thread fills its own part.
	var parts: Array[PackedVector3Array] = []
	parts.resize(ceili(float(_mesh.points.size()) / POINTS_PER_TASK))
	_weights.get_vertices(0)
	TravelGraph.run_parallel(func(part: int) -> void:
		parts[part] = _pose_part(part * POINTS_PER_TASK, moves), parts.size())
	var result := PackedVector3Array()
	for part in parts:
		result.append_array(part)
	return result


func _pose_part(first: int, moves: Array[Transform3D]) -> PackedVector3Array:
	var result := PackedVector3Array()
	for point in range(first, mini(first + POINTS_PER_TASK, _mesh.points.size())):
		var vertices := _weights.get_vertices(point)
		var count := _weights.get_influences(vertices[0])
		var position := Vector3.ZERO
		for slot in range(vertices[1] * count, (vertices[1] + 1) * count):
			var weight := _weights.weights[vertices[0]][slot]
			if weight > 0.0:
				position += moves[_weights.bones[vertices[0]][slot]] * _mesh.points[point] * weight
		result.append(position)
	return result
