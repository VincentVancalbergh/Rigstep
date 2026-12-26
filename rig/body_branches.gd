class_name BodyBranches
extends RefCounted
## Finds the arms, legs and fingers of a model, in any pose.
##
## It measures how far it is to travel from the chest to everywhere else. Every
## tip is a place that is further away than all that surrounds it. Coming back
## from there, a finger is a branch of its own until it joins the hand, and an
## arm until it joins the body.

## A branch has to stick out this much to count, in heights of the model.
const MIN_LENGTH := 0.02
## Tips closer together than this, and no longer, are fingers of one hand.
const HAND_SIZE := 0.15
const LEVELS := 60


## A finger, or an arm or leg with its fingers.
class Branch:
	var tip: int
	## How far the tip is from the chest, and where the branch joins the rest.
	var end: float
	var start := 0.0
	## Only the smaller branches: the longest finger is the limb itself.
	var fingers: Array[Branch] = []


## The middle of a branch, from where it starts to its tip.
class Path:
	var points: PackedVector3Array
	## The distance from the middle to the surface.
	var widths: PackedFloat32Array
	## How far along the path every point is.
	var lengths: PackedFloat32Array

	func get_length() -> float:
		return lengths[-1] if lengths else 0.0

	## The point at a distance from the start. It continues straight on before
	## the start.
	func sample(length: float) -> Vector3:
		if length < 0.0:
			var ahead := sample(get_length() * 0.3)
			return points[0] + ahead.direction_to(points[0]) * -length
		for i in range(1, points.size()):
			if lengths[i] >= length:
				return points[i - 1].lerp(points[i], inverse_lerp(lengths[i - 1], lengths[i], length))
		return points[-1]


## Every arm and leg, and anything else that sticks out of the body.
var limbs: Array[Branch] = []

var _mesh: MeshPoints
var _graph := TravelGraph.new()
var _distances: PackedFloat64Array
var _height: float


func _init(mesh: MeshPoints) -> void:
	_mesh = mesh
	_mesh.connect_points()
	if _mesh.triangles.is_empty():
		return
	var bounds := AABB(mesh.points[0], Vector3.ZERO)
	for point in mesh.points:
		bounds = bounds.expand(point)
	_height = bounds.size.y
	_graph.build(mesh.points, mesh.triangles, mesh.neighbours)
	var chest := _find_chest(bounds)
	if chest == null:
		return
	_distances = _graph.measure([chest]).distances
	while _graph.bridge(_distances):
		_distances = _graph.measure([chest]).distances
	_find_branches()


func get_tip(branch: Branch) -> Vector3:
	return _graph.get_position(branch.tip)


## Follows the middle of a branch.
func trace(branch: Branch) -> Path:
	var path := Path.new()
	var step := (branch.end - branch.start) / LEVELS
	var is_inside := _get_branch_points(branch)
	var sums: Array[Vector3] = []
	var totals: PackedFloat32Array = []
	var pieces: Array[PackedVector3Array] = []
	for level in LEVELS:
		sums.append(Vector3.ZERO)
		totals.append(0.0)
		pieces.append(PackedVector3Array())
	for i in range(0, _mesh.triangles.size(), 3):
		if not (is_inside.has(_mesh.triangles[i]) and is_inside.has(_mesh.triangles[i + 1]) and is_inside.has(_mesh.triangles[i + 2])):
			continue
		var nearest := INF
		var furthest := -INF
		for corner in 3:
			nearest = minf(nearest, _distances[_mesh.triangles[i + corner]])
			furthest = maxf(furthest, _distances[_mesh.triangles[i + corner]])
		for level in range(maxi(ceili((nearest - branch.start) / step), 0), mini(int((furthest - branch.start) / step) + 1, LEVELS)):
			var piece := _cross_triangle(i, branch.start + level * step)
			if piece.size() == 2:
				var length := piece[0].distance_to(piece[1])
				sums[level] += (piece[0] + piece[1]) / 2.0 * length
				totals[level] += length
				pieces[level].append_array(piece)
	for level in LEVELS:
		if totals[level] == 0.0:
			continue
		var middle := sums[level] / totals[level]
		var width := 0.0
		for i in range(0, pieces[level].size(), 2):
			var length := pieces[level][i].distance_to(pieces[level][i + 1])
			width += middle.distance_to((pieces[level][i] + pieces[level][i + 1]) / 2.0) * length
		_add_to_path(path, middle, width / totals[level])
	_add_to_path(path, get_tip(branch), 0.0)
	return path


## How far a line can go before it leaves the model.
func get_room(from: Vector3, direction: Vector3, furthest: float) -> float:
	var room := 0.0
	while room < furthest:
		var next := room + _graph.cell_size * 0.5
		if not _graph.find_entry(from + direction * next, from + direction * next).is_inside():
			break
		room = next
	return room


## The depth of the front of the model at a place.
func find_front(at: Vector3, furthest: float) -> float:
	return at.z + get_room(at, Vector3.BACK, furthest)


## The depth halfway between the front and the back of the model at a place.
func find_middle(at: Vector3, furthest: float) -> float:
	return at.z + (get_room(at, Vector3.BACK, furthest) - get_room(at, Vector3.FORWARD, furthest)) / 2.0


func _add_to_path(path: Path, point: Vector3, width: float) -> void:
	path.lengths.append(path.lengths[-1] + path.points[-1].distance_to(point) if path.points else 0.0)
	path.points.append(point)
	path.widths.append(width)


# Where a triangle is exactly this far from the chest: a line, or nothing.
func _cross_triangle(first: int, distance: float) -> PackedVector3Array:
	var ends := PackedVector3Array()
	for corner in 3:
		var a := _mesh.triangles[first + corner]
		var b := _mesh.triangles[first + (corner + 1) % 3]
		if (_distances[a] < distance) != (_distances[b] < distance):
			ends.append(_mesh.points[a].lerp(_mesh.points[b], inverse_lerp(_distances[a], _distances[b], distance)))
	return ends


# Everything that is attached to the tip without passing the start.
func _get_branch_points(branch: Branch) -> Dictionary:
	var found := {branch.tip: true}
	var waiting := PackedInt32Array([branch.tip])
	# Just after the start, because the place where it joins belongs to both.
	var start := branch.start + _height * 0.0001
	var next := 0
	while next < waiting.size():
		for other in _graph.get_links(waiting[next]):
			if not found.has(other) and _distances[other] > start and is_finite(_distances[other]):
				found[other] = true
				waiting.append(other)
		next += 1
	return found


# The middle of the chest. A model with wings or a cape is much deeper than its
# body, so try several places and take the thickest one.
func _find_chest(bounds: AABB) -> TravelGraph.Entry:
	var center := bounds.get_center()
	var best: TravelGraph.Entry = null
	var places := PackedVector3Array()
	# Along X as well, because the model can stand sideways.
	for axis: int in [Vector3.AXIS_Z, Vector3.AXIS_X]:
		# With a long tail, the body is only a small part of the depth.
		var count := maxi(ceili(bounds.size[axis] / _height * 10.0), 10)
		for i in range(1, count):
			var at := center
			at[axis] = bounds.position[axis] + bounds.size[axis] * i / count
			places.append(at)
	for at in places:
		var from := Vector3(at.x, bounds.position.y + _height * 0.52, at.z)
		var to := Vector3(at.x, bounds.position.y + _height * 0.72, at.z)
		var entry := _graph.find_entry(from, to)
		if entry.is_inside() and (best == null or entry.thickness * entry.start.distance_to(entry.end) > best.thickness * best.start.distance_to(best.end)):
			best = entry
	return best


# Visits everything from far to near, and joins what is attached. Two groups
# that meet are two branches.
func _find_branches() -> void:
	var order: Array[Vector2] = []
	for node in _distances.size():
		if is_finite(_distances[node]):
			order.append(Vector2(-_distances[node], node))
	order.sort()
	var parents := PackedInt32Array()
	parents.resize(_distances.size())
	parents.fill(-1)
	# The branch of every group that sticks out, by its tip.
	var branches := {}
	for item in order:
		var node := int(item.y)
		var distance := _distances[node]
		parents[node] = node
		for other in _graph.get_links(node):
			if parents[other] < 0:
				continue
			var far := _find_group(parents, node)
			var near := _find_group(parents, other)
			if far == near:
				continue
			if _distances[far] < _distances[near]:
				var swap := far
				far = near
				near = swap
			parents[near] = far
			if _distances[near] - distance > _height * MIN_LENGTH:
				_join(_get_branch(branches, far), _get_branch(branches, near), distance)
	for branch: Branch in branches.values():
		if branch.start > 0.0 and branch.end - branch.start > _height * 0.1:
			limbs.append(branch)


func _join(far: Branch, near: Branch, distance: float) -> void:
	# The feet can be close together too, but they join much further back.
	if near.end - distance < _height * HAND_SIZE and get_tip(far).distance_to(get_tip(near)) < _height * HAND_SIZE:
		if far.start == 0.0 and near.start == 0.0:
			var finger := Branch.new()
			finger.tip = near.tip
			finger.end = near.end
			finger.start = distance
			far.fingers.append(finger)
			far.fingers.append_array(near.fingers)
		return
	for branch: Branch in [far, near]:
		if branch.start == 0.0:
			branch.start = distance


func _get_branch(branches: Dictionary, group: int) -> Branch:
	if not branches.has(group):
		var branch := Branch.new()
		branch.tip = group
		branch.end = _distances[group]
		branches[group] = branch
	return branches[group]


func _find_group(parents: PackedInt32Array, node: int) -> int:
	while parents[node] != node:
		node = parents[node]
	return node
