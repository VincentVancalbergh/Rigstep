class_name PaintedWeights
extends RefCounted
## The weights of the model: automatic ones, or those of the file, with the
## painted ones on top.
##
## Only the weight of a painted bone on a painted point is fixed. The other
## bones share what is left there, so they still follow the automatic weights.
## A rigid point follows a single bone, until it is released.

const TINY := 0.0001
## Marks a rigid point among its painted bones.
const RIGID := -1

var mesh: MeshPoints
## The weights to use, with one entry per surface of the model.
var bones: Array[PackedInt32Array] = []
var weights: Array[PackedFloat32Array] = []

# The weights below the paint.
var _base_bones: Array[PackedInt32Array] = []
var _base_weights: Array[PackedFloat32Array] = []
# For every painted point: a dictionary with the weight of every painted bone.
# These dictionaries are never changed, only replaced, so undo can keep them.
var _painted := {}
# For every point: its surfaces and vertices, in pairs.
var _vertices: Array[PackedInt32Array] = []
var _rig: Rig


func _init(mesh_points: MeshPoints, rig: Rig) -> void:
	mesh = mesh_points
	_rig = rig


## Replaces the weights below the paint.
func set_base(base_bones: Array[PackedInt32Array], base_weights: Array[PackedFloat32Array]) -> void:
	_base_bones = base_bones
	_base_weights = base_weights
	bones = base_bones.duplicate(true)
	weights = base_weights.duplicate(true)
	for point: int in _painted:
		_mix_point(point)


func is_painted() -> bool:
	return not _painted.is_empty()


## Everything that was painted, or only that on some points, for
## [method restore].
func get_painted(points: Variant = null) -> Dictionary:
	if points == null:
		return _painted.duplicate()
	var result := {}
	for point: int in points:
		result[point] = _painted.get(point)
	return result


## Puts back what [method get_painted] returned. A point without paint is null.
func restore(painted: Dictionary) -> void:
	for point: int in painted:
		if painted[point] == null:
			_painted.erase(point)
		else:
			_painted[point] = painted[point]
		_mix_point(point)


## Replaces all paint. It shows with the next [method set_base].
func replace_painted(painted: Dictionary) -> void:
	_painted = painted.duplicate()


## Removes all paint, except that of rigid points.
func clear() -> void:
	for point: int in _painted.keys():
		if not is_rigid(point):
			_painted.erase(point)
			_mix_point(point)


## Makes a point follow only [param bone]. Painting does not change it any more.
func make_rigid(point: int, bone: int) -> void:
	_painted[point] = {bone: 1.0, RIGID: 1.0}
	_mix_point(point)


## Gives a rigid point its automatic weights again.
func release(point: int) -> void:
	if is_rigid(point):
		_painted.erase(point)
		_mix_point(point)


func is_rigid(point: int) -> bool:
	return _painted.has(point) and _painted[point].has(RIGID)


func get_weight(point: int, bone: int) -> float:
	var vertices := get_vertices(point)
	return get_vertex_weight(vertices[0], vertices[1], bone)


func get_vertex_weight(surface: int, vertex: int, bone: int) -> float:
	var count := get_influences(surface)
	var result := 0.0
	for slot in range(vertex * count, (vertex + 1) * count):
		if bones[surface][slot] == bone:
			result += weights[surface][slot]
	return result


## The number of bones that can move one vertex. Files can have eight instead
## of four.
func get_influences(surface: int) -> int:
	return weights[surface].size() / mesh.surface_points[surface].size()


## The surfaces and vertices of a point, in pairs.
func get_vertices(point: int) -> PackedInt32Array:
	if _vertices.is_empty():
		_vertices.resize(mesh.points.size())
		for surface in mesh.surface_points.size():
			var ids := mesh.surface_points[surface]
			for vertex in ids.size():
				_vertices[ids[vertex]].append(surface)
				_vertices[ids[vertex]].append(vertex)
	return _vertices[point]


## Paints one weight. The other painted bones make room in proportion, so
## together they never pass one.
func set_weight(point: int, bone: int, weight: float) -> void:
	var before := get_weight(point, bone)
	if absf(before - weight) < TINY or is_rigid(point):
		return
	var painted: Dictionary = _painted.get(point, {}).duplicate()
	var room := (1.0 - weight) / (1.0 - before) if before < 1.0 - TINY else 0.0
	for other: int in painted:
		painted[other] = painted[other] * room
	painted[bone] = weight
	_painted[point] = painted
	_mix_point(point)


func _mix_point(point: int) -> void:
	var painted: Dictionary = _painted.get(point, {})
	var vertices := get_vertices(point)
	for i in range(0, vertices.size(), 2):
		var surface := vertices[i]
		var count := get_influences(surface)
		var slot := vertices[i + 1] * count
		var mixed := _mix(point, painted, surface, slot, count)
		for bone: int in mixed:
			bones[surface][slot] = bone
			weights[surface][slot] = mixed[bone]
			slot += 1
		while slot < (vertices[i + 1] + 1) * count:
			bones[surface][slot] = 0
			weights[surface][slot] = 0.0
			slot += 1


func _mix(point: int, painted: Dictionary, surface: int, first_slot: int, count: int) -> Dictionary:
	var mixed := {}
	if painted.has(RIGID):
		for bone: int in painted:
			if bone != RIGID:
				return {bone: 1.0}
	for bone: int in painted:
		if painted[bone] > TINY:
			mixed[bone] = painted[bone]
	_drop_weakest(mixed, count)
	var others := {}
	for slot in range(first_slot, first_slot + count):
		var bone := _base_bones[surface][slot]
		if _base_weights[surface][slot] > 0.0 and not painted.has(bone):
			others[bone] = others.get(bone, 0.0) + _base_weights[surface][slot]
	_drop_weakest(others, count - mixed.size())
	var left := 1.0 - _sum(mixed)
	if left > TINY:
		var total := _sum(others)
		if total > 0.0:
			for bone: int in others:
				mixed[bone] = others[bone] * left / total
		elif mixed.size() < count:
			var next := _find_next_bone(point, painted)
			if next >= 0:
				mixed[next] = left
	# Together always one, also when there was no other bone to give the rest to.
	var sum := _sum(mixed)
	if sum == 0.0:
		return {painted.keys()[0]: 1.0}
	for bone: int in mixed:
		mixed[bone] /= sum
	return mixed


# Where the weight goes that is taken away from the only bone of a point: to the
# nearest bone that is attached to it.
func _find_next_bone(point: int, painted: Dictionary) -> int:
	var strongest := -1
	for bone: int in painted:
		if strongest < 0 or painted[bone] > painted[strongest]:
			strongest = bone
	var candidates := _rig.get_bone_children(strongest)
	candidates.append(_rig.get_bone_parent(strongest))
	var next := -1
	var nearest := INF
	for bone in candidates:
		if bone < 0 or painted.has(bone) or _rig.unweighted_bones.has(bone):
			continue
		var position := mesh.points[point]
		var on_bone := Geometry3D.get_closest_point_to_segment(position, _rig.joint_positions[bone], _rig.get_bone_end(bone))
		if position.distance_to(on_bone) < nearest:
			nearest = position.distance_to(on_bone)
			next = bone
	return next


static func _drop_weakest(values: Dictionary, count: int) -> void:
	while values.size() > count:
		var weakest: int = values.keys()[0]
		for bone: int in values:
			if values[bone] < values[weakest]:
				weakest = bone
		values.erase(weakest)


static func _sum(values: Dictionary) -> float:
	var total := 0.0
	for bone: int in values:
		total += values[bone]
	return total
