class_name TravelGraph
extends RefCounted
## Measures how far it is to travel through a model, without leaving it.
##
## Two parts that nearly touch, such as a hand next to a leg, are close in a
## straight line but far apart to travel. The graph has a node for every point
## of the surface, followed by nodes for a grid of cells inside the model.

## Number of cells along the longest side of the model.
const RESOLUTION := 100
## How far apart, in cells, separate parts can be and still count as attached.
const BRIDGE_REACH := 3
## A hollow is at least this wide everywhere around its middle, in cells. The
## part of its sides that is open is no larger than this.
const HOLLOW_SIZE := 3
const HOLLOW_LEAK := 0.1

var cell_size := 0.0

var _points: PackedVector3Array
var _triangles: PackedInt32Array
var _neighbours: Array[PackedInt32Array]
var _origin := Vector3.ZERO
var _size := Vector3i.ZERO
var _strides: Array[int] = [1, 1, 1]

# Per axis: the triangles that a line along that axis can hit, for every column.
var _columns: Array[Array] = [[], [], []]
# Per axis: which cells are inside, and which are open to the next cell.
var _inside: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray(), PackedByteArray()]
var _open: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray(), PackedByteArray()]
# Per axis: which cells have a surface on both sides, and which have none
# between them and the next cell.
var _between: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray(), PackedByteArray()]
var _clear: Array[PackedByteArray] = [PackedByteArray(), PackedByteArray(), PackedByteArray()]
# Which cells are in an empty space inside the model. Empty when it has none.
var _hollow: PackedByteArray
# Per axis: what can be seen from the cells, as cell, triangle and position.
var _seen_cells: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
var _seen_triangles: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
var _seen_positions: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array(), PackedFloat32Array()]

var _cell_nodes: PackedInt32Array
# The cells that have a node, in the order of their nodes.
var _cells: PackedInt32Array
var _links: Array[PackedInt32Array] = []
var _lengths: Array[PackedFloat32Array] = []
# The same links in one row, because threads slow each other down when they
# read many small arrays. The links of a node start at its number in the first.
var _flat_starts: PackedInt32Array
var _flat_links: PackedInt32Array
var _flat_lengths: PackedFloat32Array


## Where a bone enters the graph.
class Entry:
	var nodes := PackedInt32Array()
	var distances := PackedFloat32Array()
	## How far along the bone every node is seen from.
	var positions := PackedFloat32Array()
	## The part of the bone that is inside the model.
	var start := Vector3.INF
	var end := Vector3.INF
	## The distance from the bone to the surface around it.
	var thickness := 0.0

	var _direction := Vector3.ZERO
	var _gaps := PackedFloat32Array()

	func is_inside() -> bool:
		return not nodes.is_empty()

	func add(node: int, distance: float, sample: Vector3) -> void:
		nodes.append(node)
		distances.append(distance)
		positions.append(sample.distance_to(start))


## The way from bones to every node.
class Travel:
	var distances := PackedFloat64Array()
	## How far along the bone the way starts.
	var positions := PackedFloat32Array()


## Prepares the graph. [param triangles] has three points per triangle, and
## [param neighbours] the points that share an edge with each point.
func build(points: PackedVector3Array, triangles: PackedInt32Array, neighbours: Array[PackedInt32Array]) -> void:
	_points = points
	_triangles = triangles
	_neighbours = neighbours
	_link_points()
	_flatten()
	if triangles.is_empty():
		return
	_create_grid()
	run_parallel(_fill_columns, 3)
	run_parallel(_look_along_axis, 3)
	_find_hollows()
	run_parallel(_scan_axis, 3)
	_link_cells()
	_flatten()


## Finds the nodes that can be seen from the part of a bone inside the model.
func find_entry(start: Vector3, end: Vector3) -> Entry:
	var entry := Entry.new()
	if cell_size == 0.0:
		return entry
	entry._direction = start.direction_to(end)
	var steps := maxi(ceili(start.distance_to(end) / cell_size), 1)
	for i in steps + 1:
		var sample := start.lerp(end, float(i) / steps)
		if _enter_at(sample, entry):
			entry.end = sample
	if not entry._gaps.is_empty():
		entry._gaps.sort()
		entry.thickness = entry._gaps[entry._gaps.size() / 2]
	return entry


## Finds the shortest way from the entries to every node. The distance of nodes
## that cannot be reached is INF.
func measure(entries: Array[Entry]) -> Travel:
	var starts := _flat_starts
	var links := _flat_links
	var lengths := _flat_lengths
	# Not rounded to 32 bits: then a way could seem shorter than itself, and the
	# same nodes would be visited over and over.
	var distances := PackedFloat64Array()
	distances.resize(_links.size())
	distances.fill(INF)
	var positions := PackedFloat32Array()
	positions.resize(_links.size())
	# Nodes wait in buckets of similar distance, which saves sorting them.
	var width := maxf(cell_size * 0.5, 0.000001)
	var buckets: Array[PackedInt32Array] = []
	for entry in entries:
		for i in entry.nodes.size():
			var node := entry.nodes[i]
			if entry.distances[i] < distances[node]:
				distances[node] = entry.distances[i]
				positions[node] = entry.positions[i]
				_put(buckets, int(entry.distances[i] / width), node)
	var current := 0
	while current < buckets.size():
		var bucket := buckets[current]
		var next := 0
		while next < bucket.size():
			var node := bucket[next]
			next += 1
			var distance := distances[node]
			if int(distance / width) != current:
				continue # It was reached by a shorter way in the meantime.
			for i in range(starts[node], starts[node + 1]):
				var other := links[i]
				var total := distance + lengths[i]
				if total < distances[other]:
					distances[other] = total
					positions[other] = positions[node]
					var slot := int(total / width)
					if slot == current:
						bucket.append(other)
					else:
						_put(buckets, slot, other)
		buckets[current] = PackedInt32Array()
		current += 1
	var travel := Travel.new()
	travel.distances = distances
	travel.positions = positions
	return travel


## The nodes that are attached to a node.
func get_links(node: int) -> PackedInt32Array:
	return _links[node]


## Where a node is: a point of the surface or the middle of a cell.
func get_position(node: int) -> Vector3:
	if node < _points.size():
		return _points[node]
	return _get_center(_cells[node - _points.size()])


## Attaches separate parts that no bone reaches, such as armour, to the parts
## that they lie on. Returns false when there is nothing left to attach.
func bridge(distances: PackedFloat64Array) -> bool:
	var reached := {}
	var lost := PackedInt32Array()
	for point in _points.size():
		if is_inf(distances[point]):
			lost.append(point)
		else:
			_get_or_add_list(reached, _get_cell(_points[point])).append(point)
	if lost.is_empty() or reached.is_empty() or cell_size == 0.0:
		return false
	var found := false
	for part in _get_parts(lost):
		var others := PackedInt32Array()
		var gaps := PackedFloat32Array()
		var smallest := INF
		for point in part:
			var other := _find_nearest(_points[point], reached)
			others.append(other)
			gaps.append(INF if other < 0 else _points[point].distance_to(_points[other]))
			smallest = minf(smallest, gaps[-1])
		# Only where the part lies closest. A plate on a hip can also be near a
		# hand, but does not belong to it.
		for i in part.size():
			if others[i] >= 0 and gaps[i] <= smallest * 1.5 + cell_size * 0.1:
				_link(part[i], others[i], gaps[i])
				found = true
	if found:
		_flatten()
	return found


## Runs an action on all processor cores and waits for it.
static func run_parallel(action: Callable, count: int) -> void:
	if count == 0:
		return
	# High priority, because this waits on a low priority thread itself.
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(action, count, -1, true))


# --- Building ---


func _link_points() -> void:
	_links.resize(_points.size())
	_lengths.resize(_points.size())
	for point in _points.size():
		var lengths := PackedFloat32Array()
		for other in _neighbours[point]:
			lengths.append(_points[point].distance_to(_points[other]))
		_links[point] = _neighbours[point].duplicate()
		_lengths[point] = lengths


func _flatten() -> void:
	_flat_starts = PackedInt32Array([0])
	_flat_links = PackedInt32Array()
	_flat_lengths = PackedFloat32Array()
	for node in _links.size():
		_flat_links.append_array(_links[node])
		_flat_lengths.append_array(_lengths[node])
		_flat_starts.append(_flat_links.size())


func _create_grid() -> void:
	var bounds := AABB(_points[0], Vector3.ZERO)
	for point in _points:
		bounds = bounds.expand(point)
	cell_size = maxf(bounds.get_longest_axis_size() / RESOLUTION, 0.000001)
	# An uneven margin keeps the lines away from edges on round coordinates.
	_origin = bounds.position - Vector3(0.5371, 0.5713, 0.5519) * cell_size
	for axis in 3:
		_size[axis] = ceili((bounds.end[axis] - _origin[axis]) / cell_size) + 1
	_strides = [1, _size.x, _size.x * _size.y]


# Looks for the surface along the axis, through every column of cells.
func _look_along_axis(axis: int) -> void:
	var u := (axis + 1) % 3
	var v := (axis + 2) % 3
	var inside := PackedByteArray()
	inside.resize(_size.x * _size.y * _size.z)
	var between := inside.duplicate()
	var clear := inside.duplicate()
	for column in _columns[axis].size():
		var at_u := column % _size[u]
		var at_v := column / _size[u]
		var first := at_u * _strides[u] + at_v * _strides[v]
		var hits := _get_hits(axis, column, _origin[u] + (at_u + 0.5) * cell_size, _origin[v] + (at_v + 0.5) * cell_size)
		var next := 0
		var depth := 0
		for i in _size[axis]:
			var cell := first + i * _strides[axis]
			var before := next
			while next < hits.size() and hits[next].x < _origin[axis] + (i + 0.5) * cell_size:
				depth += int(hits[next].y)
				next += 1
			if next == before and i > 0:
				clear[cell - _strides[axis]] = 1
			inside[cell] = int(depth > 0)
			between[cell] = int(next > 0 and next < hits.size())
	_inside[axis] = inside
	_between[axis] = between
	_clear[axis] = clear


# Some models are a thin shell, with nothing inside. They have to move as if they
# were solid. An empty space counts when the model is all around it, unlike the
# space below a skirt or next to an arm.
func _find_hollows() -> void:
	_hollow = PackedByteArray()
	var empty := PackedByteArray()
	empty.resize(_inside[0].size())
	for cell in empty.size():
		if _between[0][cell] and _between[1][cell] and _between[2][cell]:
			empty[cell] = int(_inside[0][cell] + _inside[1][cell] + _inside[2][cell] < 2)
	var visited := empty.duplicate()
	visited.fill(0)
	for first in empty.size():
		if empty[first] == 0 or visited[first]:
			continue
		visited[first] = 1
		var space := PackedInt32Array([first])
		var sides := 0
		var leaks := 0
		var next := 0
		while next < space.size():
			var cell := space[next]
			next += 1
			# These cells have a surface on both sides, so none is at the border.
			for axis in 3:
				for other: int in [cell - _strides[axis], cell + _strides[axis]]:
					if _clear[axis][mini(cell, other)] == 0:
						sides += 1
					elif empty[other] == 0:
						sides += 1
						leaks += 1
					elif visited[other] == 0:
						visited[other] = 1
						space.append(other)
		if leaks <= sides * HOLLOW_LEAK and _is_wide(space):
			if _hollow.is_empty():
				_hollow.resize(empty.size())
			for cell in space:
				_hollow[cell] = 1


# Whether a cube of cells fits in a space somewhere.
func _is_wide(space: PackedInt32Array) -> bool:
	if space.size() < HOLLOW_SIZE ** 3:
		return false
	var cells := {}
	for cell in space:
		cells[cell] = true
	for cell in space:
		var fits := true
		for i in HOLLOW_SIZE ** 3:
			if not cells.has(cell + i % HOLLOW_SIZE * _strides[0] + i / HOLLOW_SIZE % HOLLOW_SIZE * _strides[1] + i / (HOLLOW_SIZE * HOLLOW_SIZE) * _strides[2]):
				fits = false
				break
		if fits:
			return true
	return false


# Follows a line along the axis through every column of cells.
func _scan_axis(axis: int) -> void:
	var u := (axis + 1) % 3
	var v := (axis + 2) % 3
	var inside := PackedByteArray()
	inside.resize(_size.x * _size.y * _size.z)
	var open := inside.duplicate()
	for column in _columns[axis].size():
		if _columns[axis][column].is_empty():
			continue
		var at_u := column % _size[u]
		var at_v := column / _size[u]
		var first := at_u * _strides[u] + at_v * _strides[v]
		var hits := _get_hits(axis, column, _origin[u] + (at_u + 0.5) * cell_size, _origin[v] + (at_v + 0.5) * cell_size)
		var next := 0
		var depth := 0
		for i in _size[axis]:
			var cell := first + i * _strides[axis]
			var center := _origin[axis] + (i + 0.5) * cell_size
			var before := next
			var was_inside := depth > 0
			var stays_inside := was_inside
			while next < hits.size() and hits[next].x < center:
				if stays_inside:
					_see(axis, cell - _strides[axis], hits[next])
				depth += int(hits[next].y)
				stays_inside = stays_inside and depth > 0
				next += 1
			if was_inside and stays_inside:
				open[cell - _strides[axis]] = 1
			if depth > 0:
				inside[cell] = 1
				var depth_back := depth
				for hit in range(next - 1, before - 1, -1):
					_see(axis, cell, hits[hit])
					depth_back -= int(hits[hit].y)
					if depth_back <= 0:
						break
			elif next == hits.size():
				break
	_inside[axis] = inside
	_open[axis] = open


func _see(axis: int, cell: int, hit: Vector3) -> void:
	_seen_cells[axis].append(cell)
	_seen_triangles[axis].append(int(hit.z))
	_seen_positions[axis].append(hit.x)


func _fill_columns(axis: int) -> void:
	var u := (axis + 1) % 3
	var v := (axis + 2) % 3
	var columns: Array[PackedInt32Array] = []
	columns.resize(_size[u] * _size[v])
	for triangle in _triangles.size() / 3:
		var a := (_points[_triangles[triangle * 3]] - _origin) / cell_size
		var b := (_points[_triangles[triangle * 3 + 1]] - _origin) / cell_size
		var c := (_points[_triangles[triangle * 3 + 2]] - _origin) / cell_size
		var last_u := int(maxf(a[u], maxf(b[u], c[u])))
		for at_v in range(int(minf(a[v], minf(b[v], c[v]))), int(maxf(a[v], maxf(b[v], c[v]))) + 1):
			for at_u in range(int(minf(a[u], minf(b[u], c[u]))), last_u + 1):
				columns[at_u + at_v * _size[u]].append(triangle)
	_columns[axis] = columns


# Where a line along the axis passes through the surface, in order. Every hit
# has the position on the line, 1 to go in or -1 to go out, and the triangle.
func _get_hits(axis: int, column: int, line_u: float, line_v: float) -> PackedVector3Array:
	var u := (axis + 1) % 3
	var v := (axis + 2) % 3
	var hits := PackedVector3Array()
	var triangles: PackedInt32Array = _columns[axis][column]
	for triangle in triangles:
		var a := _points[_triangles[triangle * 3]]
		var b := _points[_triangles[triangle * 3 + 1]]
		var c := _points[_triangles[triangle * 3 + 2]]
		var au := a[u] - line_u
		var av := a[v] - line_v
		var bu := b[u] - line_u
		var bv := b[v] - line_v
		var cu := c[u] - line_u
		var cv := c[v] - line_v
		var for_a := bu * cv - bv * cu
		var for_b := cu * av - cv * au
		var for_c := au * bv - av * bu
		if (for_a > 0.0) != (for_b > 0.0) or (for_b > 0.0) != (for_c > 0.0):
			continue
		var area := for_a + for_b + for_c
		if area == 0.0:
			continue
		# Front faces are clockwise in Godot.
		hits.append(Vector3((a[axis] * for_a + b[axis] * for_b + c[axis] * for_c) / area, signf(area), triangle))
	hits.sort()
	if _hollow:
		_skip_hollows(axis, column, hits)
	return hits


# The walls of an empty space inside the model do not lead outside.
func _skip_hollows(axis: int, column: int, hits: PackedVector3Array) -> void:
	var u := (axis + 1) % 3
	var v := (axis + 2) % 3
	var first := column % _size[u] * _strides[u] + column / _size[u] * _strides[v]
	var depth := 0
	for i in hits.size() - 1:
		depth += int(hits[i].y)
		if depth > 0:
			continue
		var count := 0
		var hollow := 0
		for at in range(ceili((hits[i].x - _origin[axis]) / cell_size - 0.5), ceili((hits[i + 1].x - _origin[axis]) / cell_size - 0.5)):
			count += 1
			hollow += _hollow[first + at * _strides[axis]]
		if hollow * 2 > count and hits[i].y < 0.0 and hits[i + 1].y > 0.0:
			hits[i].y = 0.0
			hits[i + 1].y = 0.0
			depth = 1


func _link_cells() -> void:
	# A model with holes can fool a line along one axis, so two must agree.
	_cell_nodes.resize(_inside[0].size())
	_cell_nodes.fill(-1)
	_cells.clear()
	for cell in _cell_nodes.size():
		if _inside[0][cell] + _inside[1][cell] + _inside[2][cell] >= 2:
			_cell_nodes[cell] = _points.size() + _cells.size()
			_cells.append(cell)
	for i in _cells.size():
		_links.append(PackedInt32Array())
		_lengths.append(PackedFloat32Array())

	for axis in 3:
		for i in _seen_cells[axis].size():
			var cell := _seen_cells[axis][i]
			if _cell_nodes[cell] < 0:
				continue
			var spot := _get_center(cell)
			var depth := absf(_seen_positions[axis][i] - spot[axis])
			spot[axis] = _seen_positions[axis][i]
			for corner in 3:
				var point := _triangles[_seen_triangles[axis][i] * 3 + corner]
				_link(_cell_nodes[cell], point, depth + spot.distance_to(_points[point]))

	var directions: Array[Vector3i] = []
	for x in range(-1, 2):
		for y in range(-1, 2):
			for z in range(-1, 2):
				if x * 9 + y * 3 + z > 0:
					directions.append(Vector3i(x, y, z))
	for cell in _cells:
		for direction in directions:
			var other := _step(cell, direction)
			if other >= 0:
				_link(_cell_nodes[cell], _cell_nodes[other], direction.length() * cell_size)


# Walks to a neighbouring cell one axis at a time, in any order that does not
# leave the model. Returns -1 when there is none.
func _step(cell: int, direction: Vector3i) -> int:
	for axis in 3:
		var side := direction[axis]
		if side == 0:
			continue
		var other := cell + side * _strides[axis]
		if _open[axis][cell if side > 0 else other] == 0 or _cell_nodes[other] < 0:
			continue
		var rest := direction
		rest[axis] = 0
		if rest == Vector3i.ZERO:
			return other
		var last := _step(other, rest)
		if last >= 0:
			return last
	return -1


func _link(a: int, b: int, length: float) -> void:
	_links[a].append(b)
	_lengths[a].append(length)
	_links[b].append(a)
	_lengths[b].append(length)


func _get_center(cell: int) -> Vector3:
	var at := Vector3i(cell % _size.x, cell / _size.x % _size.y, cell / _strides[2])
	return _origin + (Vector3(at) + Vector3.ONE * 0.5) * cell_size


func _get_cell(position: Vector3) -> Vector3i:
	return Vector3i(((position - _origin) / cell_size).floor())


# --- Bones ---


# Returns false when the sample is not inside the model.
func _enter_at(sample: Vector3, entry: Entry) -> bool:
	# In a symmetric model, a bone often runs exactly along an edge. A line there
	# would hit both triangles or neither, so stay a little beside it.
	sample += Vector3(0.0137, 0.0171, 0.0113) * cell_size
	var at := _get_cell(sample)
	for axis in 3:
		if at[axis] < 0 or at[axis] >= _size[axis]:
			return false
	var hits_per_axis: Array[PackedVector3Array] = []
	var depths := PackedInt32Array()
	var votes := 0
	for axis in 3:
		var u := (axis + 1) % 3
		var v := (axis + 2) % 3
		var hits := _get_hits(axis, at[u] + at[v] * _size[u], sample[u], sample[v])
		var depth := 0
		for hit in hits:
			if hit.x < sample[axis]:
				depth += int(hit.y)
		hits_per_axis.append(hits)
		depths.append(depth)
		votes += 1 if depth > 0 else 0
	if votes < 2:
		return false
	if entry.start == Vector3.INF:
		entry.start = sample

	for axis in 3:
		var hits := hits_per_axis[axis]
		var before := hits.bsearch(Vector3(sample[axis], -2, 0))
		var depth := depths[axis]
		for i in range(before, hits.size()):
			if depth <= 0:
				break
			_enter_triangle(sample, axis, hits[i], entry)
			depth += int(hits[i].y)
		depth = depths[axis]
		for i in range(before - 1, -1, -1):
			if depth <= 0:
				break
			_enter_triangle(sample, axis, hits[i], entry)
			depth -= int(hits[i].y)
	_enter_cells(sample, entry)
	return true


func _enter_triangle(sample: Vector3, axis: int, hit: Vector3, entry: Entry) -> void:
	var spot := sample
	spot[axis] = hit.x
	for corner in 3:
		var point := _triangles[int(hit.z) * 3 + corner]
		entry.add(point, sample.distance_to(spot) + spot.distance_to(_points[point]), sample)
	# Lines that run along the bone say nothing about its thickness.
	if absf(entry._direction[axis]) < 0.8:
		entry._gaps.append((spot - sample).slide(entry._direction).length() if entry._direction != Vector3.ZERO else sample.distance_to(spot))


# Enters the cells around the sample that are not behind a surface.
func _enter_cells(sample: Vector3, entry: Entry) -> void:
	var corner := Vector3i(((sample - _origin) / cell_size - Vector3.ONE * 0.5).floor())
	var triangles := {}
	for x in 2:
		for y in 2:
			for triangle: int in _columns[2][clampi(corner.x + x, 0, _size.x - 1) + clampi(corner.y + y, 0, _size.y - 1) * _size.x]:
				triangles[triangle] = true
	for i in 8:
		var at := corner + Vector3i(i & 1, i >> 1 & 1, i >> 2)
		if at != at.clamp(Vector3i.ZERO, _size - Vector3i.ONE):
			continue
		var cell := at.x + at.y * _strides[1] + at.z * _strides[2]
		if _cell_nodes[cell] < 0:
			continue
		var center := _get_center(cell)
		var blocked := false
		for triangle: int in triangles:
			var a := _points[_triangles[triangle * 3]]
			var b := _points[_triangles[triangle * 3 + 1]]
			var c := _points[_triangles[triangle * 3 + 2]]
			if Geometry3D.segment_intersects_triangle(sample, center, a, b, c) != null:
				blocked = true
				break
		if not blocked:
			entry.add(_cell_nodes[cell], sample.distance_to(center), sample)


# --- Separate parts ---


# Splits points into parts that are connected by edges.
func _get_parts(points: PackedInt32Array) -> Array[PackedInt32Array]:
	var parts: Array[PackedInt32Array] = []
	var visited := {}
	for first in points:
		if visited.has(first):
			continue
		visited[first] = true
		var part := PackedInt32Array([first])
		var next := 0
		while next < part.size():
			for neighbour in _neighbours[part[next]]:
				if not visited.has(neighbour):
					visited[neighbour] = true
					part.append(neighbour)
			next += 1
		parts.append(part)
	return parts


func _find_nearest(position: Vector3, reached: Dictionary) -> int:
	var cell := _get_cell(position)
	var nearest := -1
	var nearest_distance := cell_size * BRIDGE_REACH
	for x in range(-BRIDGE_REACH, BRIDGE_REACH + 1):
		for y in range(-BRIDGE_REACH, BRIDGE_REACH + 1):
			for z in range(-BRIDGE_REACH, BRIDGE_REACH + 1):
				for other: int in reached.get(cell + Vector3i(x, y, z), []):
					var distance := position.distance_to(_points[other])
					if distance < nearest_distance:
						nearest = other
						nearest_distance = distance
	return nearest


# --- Helpers ---


static func _put(buckets: Array[PackedInt32Array], slot: int, node: int) -> void:
	while buckets.size() <= slot:
		buckets.append(PackedInt32Array())
	buckets[slot].append(node)


static func _get_or_add_list(lists: Dictionary, key: Vector3i) -> Array:
	return lists.get_or_add(key, [])
