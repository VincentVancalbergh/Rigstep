class_name AutoWeights
extends RefCounted
## Proposes skin weights from the distance between vertices and bones, then
## smooths them along the edges of the mesh.
##
## The distance is the way to travel through the model. That way a hand does not
## pull at the clothes next to it. What lies behind the joint of a bone counts as
## further away, so an upper arm does not pull at the ribs.
##
## Collect everything from the scene in [member mesh] and with
## [method add_bone] first. [method solve] and [method weigh] do not touch the
## scene, so they can run on a worker thread.

## Godot and glTF store four bones per vertex.
const INFLUENCES := 4
## Higher values make every bone keep more to its own part of the mesh.
const FALLOFF := 6.0
const SMOOTH_PASSES := 4
const MIN_WEIGHT := 0.02
## A way through the model is never perfectly straight. Up to this much longer
## than a straight line still counts as straight.
const DETOUR_TOLERANCE := 1.2
## The same, as a number of cells of the graph.
const DETOUR_SLACK := 2.0
## How much further away a bone counts for what lies behind its joint, such as
## the ribs for an upper arm.
const BEHIND_JOINT := 1.0
## Where that starts and where it is complete, in times the thickness of the
## limb around the bone: how far the point is from the bone...
const BEHIND_FROM := 1.3
const BEHIND_TO := 2.2
## ...and how far along the bone the way to it starts. An armpit is lower than
## the joint, so this is not right at the start.
const JOINT_FROM := 1.5
const JOINT_TO := 3.0
## How far a chain reaches, in times its length.
const CHAIN_REACH := 0.5
## Where a chain takes over from the body around its root, in times the length of
## its first bone. Below zero is before the root.
const ROOT_FROM := -0.2
const ROOT_TO := 0.5
const POINTS_PER_TASK := 1000

## The model.
var mesh := MeshPoints.new()
## How far every added bone reaches, where 1 is normal. After a change, only
## [method weigh] has to run again.
var reaches: PackedFloat32Array
## One entry per surface, in the order in which the meshes were added.
var surface_bones: Array[PackedInt32Array] = []
var surface_weights: Array[PackedFloat32Array] = []

var _bones: PackedInt32Array
var _starts: PackedVector3Array
var _ends: PackedVector3Array
var _parents: PackedInt32Array
# For a bone of a chain, the length of that chain. Zero for the body.
var _chain_lengths: PackedFloat32Array
var _is_chain_root: Array[bool] = []
var _has_chains := false

var _graph := TravelGraph.new()
var _entries: Array[TravelGraph.Entry] = []
# For every bone inside the model, the way to every point.
var _travels: Array[TravelGraph.Travel] = []
# For every bone, the distance to every point.
var _distances: Array[PackedFloat32Array] = []
var _weights: Array[Dictionary] = []
var _smoothed: Array[Dictionary] = []


## [param parent] is the nearest parent bone that was added, or -1. A bone of a
## chain, such as hair, also needs the length of the whole chain.
func add_bone(bone: int, start: Vector3, end: Vector3, parent: int, chain_length := 0.0) -> void:
	_bones.append(bone)
	_starts.append(start)
	_ends.append(end)
	_parents.append(_bones.find(parent))
	_chain_lengths.append(chain_length)
	_is_chain_root.append(chain_length > 0.0 and (_parents[-1] < 0 or _chain_lengths[_parents[-1]] == 0.0))
	_has_chains = _has_chains or chain_length > 0.0
	reaches.append(1.0)


## Takes the reach of every bone of the rig, by its number.
func set_reaches(rig_reaches: PackedFloat32Array) -> void:
	for i in _bones.size():
		reaches[i] = rig_reaches[_bones[i]]


func solve() -> void:
	mesh.connect_points()
	_graph.build(mesh.points, mesh.triangles, mesh.neighbours)
	_measure_bones()
	weigh()


## Turns the distances into weights.
func weigh() -> void:
	_weights = []
	_weights.resize(mesh.points.size())
	_run_in_parts(_weigh_points)
	for i in SMOOTH_PASSES:
		_smoothed = []
		_smoothed.resize(mesh.points.size())
		_run_in_parts(_smooth_points)
		_weights = _smoothed
	_write_surfaces()


func _measure_bones() -> void:
	for i in _bones.size():
		_entries.append(_graph.find_entry(_starts[i], _ends[i]))
	var nearest := _graph.measure(_entries).distances
	while _graph.bridge(nearest):
		nearest = _graph.measure(_entries).distances
	_travels.resize(_bones.size())
	TravelGraph.run_parallel(_travel_from, _bones.size())
	_distances.resize(_bones.size())
	TravelGraph.run_parallel(_measure_bone, _bones.size())
	_travels.clear()


func _travel_from(i: int) -> void:
	if _entries[i].is_inside():
		_travels[i] = _graph.measure([_entries[i]])


# The straight distance to every point, made longer by the same factor as the
# way through the model.
func _measure_bone(i: int) -> void:
	var distances := _get_straight_distances(_starts[i], _ends[i])
	# A bone outside the model gets in through its parent bone.
	var inside := i
	while inside >= 0 and not _entries[inside].is_inside():
		inside = _parents[inside]
	if inside >= 0:
		var entry := _entries[inside]
		var travel := _travels[inside]
		var travelled := travel.distances
		var positions := travel.positions
		var has_joint := _parents[inside] >= 0 and entry.start.distance_to(entry.end) > entry.thickness * 1.5
		var straight := _get_straight_distances(entry.start, entry.end)
		var slack := _graph.cell_size * DETOUR_SLACK
		for point in distances.size():
			var detour := maxf((travelled[point] - slack) / (straight[point] * DETOUR_TOLERANCE), 1.0)
			if has_joint:
				var far := smoothstep(BEHIND_FROM, BEHIND_TO, travelled[point] / entry.thickness)
				var along := smoothstep(JOINT_FROM, JOINT_TO, positions[point] / entry.thickness)
				detour *= 1.0 + BEHIND_JOINT * far * (1.0 - along)
			distances[point] *= detour
	_distances[i] = distances


func _get_straight_distances(start: Vector3, end: Vector3) -> PackedFloat32Array:
	# A copy, because threads slow each other down when they share an array.
	var points := mesh.points.duplicate()
	var distances := PackedFloat32Array()
	distances.resize(points.size())
	var along := end - start
	var scale := 1.0 / maxf(along.length_squared(), 0.0000000001)
	for i in points.size():
		var offset := points[i] - start
		distances[i] = maxf((offset - along * clampf(offset.dot(along) * scale, 0.0, 1.0)).length(), 0.00001)
	return distances


func _weigh_points(first: int, end: int) -> void:
	var count := end - first
	var weights: Array[Dictionary] = []
	for i in count:
		weights.append({})
	# As if there were no chains, so those cannot change the body around them.
	var nearest := _add_weights(first, weights, false)
	for i in count:
		if weights[i].is_empty():
			weights[i] = _get_straight_weights(mesh.points[first + i])
	if _has_chains:
		var chain_weights: Array[Dictionary] = []
		for i in count:
			chain_weights.append({})
		var nearest_chain := _add_weights(first, chain_weights, true)
		for i in count:
			if chain_weights[i]:
				var closer := pow(nearest_chain[i] / nearest[i], FALLOFF)
				weights[i] = _lay_chains_over(first + i, weights[i], chain_weights[i], 1.0 / (1.0 + closer))
	for i in count:
		_weights[first + i] = _strongest(weights[i])


# Weighs either the bones of the body or those of chains. Returns the distance
# from every point to the nearest of those.
func _add_weights(first: int, weights: Array[Dictionary], of_chains: bool) -> PackedFloat32Array:
	var count := weights.size()
	var nearest := PackedFloat32Array()
	nearest.resize(count)
	nearest.fill(INF)
	for bone in _bones.size():
		if (_chain_lengths[bone] > 0.0) == of_chains:
			var distances := _distances[bone]
			for i in count:
				nearest[i] = minf(nearest[i], distances[first + i] / reaches[bone])
	for bone in _bones.size():
		if (_chain_lengths[bone] > 0.0) == of_chains:
			var distances := _distances[bone]
			for i in count:
				var distance := distances[first + i] / reaches[bone]
				if is_finite(distance):
					var weight := pow(nearest[i] / distance, FALLOFF)
					if weight > MIN_WEIGHT:
						weights[i][bone if of_chains else _bones[bone]] = weight
	return nearest


# A chain takes over what is close to it, up to a part of its own length, and
# past its root. The rest stays with the body.
func _lay_chains_over(point: int, body: Dictionary, chains: Dictionary, share: float) -> Dictionary:
	var total := 0.0
	for i: int in chains:
		total += chains[i]
	var result := {}
	var left := 1.0
	for i: int in chains:
		var reach := _chain_lengths[i] * CHAIN_REACH * reaches[i]
		var weight: float = chains[i] / total * share * (1.0 - smoothstep(reach * 0.6, reach * 1.2, _distances[i][point]))
		if _is_chain_root[i]:
			var along := _ends[i] - _starts[i]
			var passed := (mesh.points[point] - _starts[i]).dot(along) / maxf(along.length_squared(), 0.0000000001)
			weight *= smoothstep(ROOT_FROM, ROOT_TO, passed)
		if weight > MIN_WEIGHT:
			result[_bones[i]] = weight
			left -= weight
	var body_total := 0.0
	for bone: int in body:
		body_total += body[bone]
	for bone: int in body:
		result[bone] = body[bone] / body_total * left
	return result


# For a loose part that no bone can reach: a straight line is all there is.
func _get_straight_weights(point: Vector3) -> Dictionary:
	var distances := PackedFloat32Array()
	var nearest := INF
	for i in _bones.size():
		var is_body := _chain_lengths[i] == 0.0
		distances.append(_get_straight_distance(point, _starts[i], _ends[i]) / reaches[i] if is_body else INF)
		nearest = minf(nearest, distances[i])
	var weights := {}
	for i in _bones.size():
		var weight := pow(nearest / distances[i], FALLOFF)
		if weight > MIN_WEIGHT:
			weights[_bones[i]] = weight
	return weights


func _get_straight_distance(point: Vector3, start: Vector3, end: Vector3) -> float:
	var on_bone := Geometry3D.get_closest_point_to_segment(point, start, end)
	return maxf(point.distance_to(on_bone), 0.00001)


func _smooth_points(first: int, end: int) -> void:
	for point in range(first, end):
		var neighbours := mesh.neighbours[point]
		var mixed := _weights[point].duplicate()
		if not neighbours.is_empty():
			var share := 1.0 / neighbours.size()
			for neighbour in neighbours:
				var other := _weights[neighbour]
				for bone: int in other:
					mixed[bone] = mixed.get(bone, 0.0) + other[bone] * share
		_smoothed[point] = _strongest(mixed)


# Calls the action with the first and last point of every part.
func _run_in_parts(action: Callable) -> void:
	var run := func(part: int) -> void:
		var first := part * POINTS_PER_TASK
		action.call(first, mini(first + POINTS_PER_TASK, mesh.points.size()))
	TravelGraph.run_parallel(run, ceili(float(mesh.points.size()) / POINTS_PER_TASK))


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


func _write_surfaces() -> void:
	surface_bones.clear()
	surface_weights.clear()
	for points in mesh.surface_points:
		var bones := PackedInt32Array()
		var values := PackedFloat32Array()
		bones.resize(points.size() * INFLUENCES)
		values.resize(points.size() * INFLUENCES)
		for vertex in points.size():
			var slot := vertex * INFLUENCES
			var influences := _weights[points[vertex]]
			for bone: int in influences:
				bones[slot] = bone
				values[slot] = influences[bone]
				slot += 1
		surface_bones.append(bones)
		surface_weights.append(values)
