class_name QuadrupedFit
extends RefCounted
## Finds where the joints of a four-legged animal go, from the shape of the model.
##
## It looks for the feet, the back, the nose and the tail. Everything between
## those follows from where the joints of a standing animal usually are. The user
## can drag joints from there.

const SAMPLES := 20000
## The part of the height in which it looks for the feet.
const FEET := 0.06

# Places all over the surface, because a simple model has few points of its own.
var _samples: PackedVector3Array
var _areas: PackedFloat32Array
var _bounds: AABB
var _height: float
var _floor: float
## The middle between the left and the right feet.
var _center_x: float
var _front: Vector3
var _back: Vector3


func _init(mesh: MeshPoints) -> void:
	mesh.connect_points()
	var total := 0.0
	for i in range(0, mesh.triangles.size(), 3):
		total += _get_area(mesh, i)
	var spacing := sqrt(total / SAMPLES)
	for i in range(0, mesh.triangles.size(), 3):
		_sample_triangle(mesh, i, spacing)
	_bounds = AABB(_samples[0], Vector3.ZERO) if _samples else AABB()
	for sample in _samples:
		_bounds = _bounds.expand(sample)
	_height = _bounds.size.y
	_floor = _bounds.position.y
	_measure_feet()


## How far the model has to turn around Y to face forward (+Z), in radians: a
## number of quarter turns.
func find_turn() -> float:
	var feet := AABB(_front, Vector3.ZERO)
	var is_first := true
	for sample in _samples:
		if sample.y < _floor + _height * FEET:
			feet = AABB(sample, Vector3.ZERO) if is_first else feet.expand(sample)
			is_first = false
	var axis := Vector3.AXIS_X if feet.size.x > feet.size.z else Vector3.AXIS_Z
	# The head and neck are larger than the tail.
	var ahead := 0.0
	var behind := 0.0
	for i in _samples.size():
		if _samples[i][axis] > feet.end[axis]:
			ahead += _areas[i]
		elif _samples[i][axis] < feet.position[axis]:
			behind += _areas[i]
	if axis == Vector3.AXIS_X:
		return -PI / 2.0 if ahead >= behind else PI / 2.0
	return 0.0 if ahead >= behind else PI


## Where every joint of [param profile] goes, for a model that faces forward.
func get_positions(profile: SkeletonProfile) -> PackedVector3Array:
	var places := {}
	_place_body(places, profile)
	_place_tail(places, profile)
	for side: Array in [["Left", 1.0], ["Right", -1.0]]:
		_place_legs(places, side[0], side[1])
		_place_face(places, side[0], side[1])
	var positions := PackedVector3Array()
	for i in profile.bone_size:
		positions.append(places[String(profile.get_bone_name(i))])
	return positions


func _get_area(mesh: MeshPoints, i: int) -> float:
	var a := mesh.points[mesh.triangles[i]]
	return (mesh.points[mesh.triangles[i + 1]] - a).cross(mesh.points[mesh.triangles[i + 2]] - a).length() / 2.0


func _sample_triangle(mesh: MeshPoints, i: int, spacing: float) -> void:
	var a := mesh.points[mesh.triangles[i]]
	var ab := mesh.points[mesh.triangles[i + 1]] - a
	var ac := mesh.points[mesh.triangles[i + 2]] - a
	var longest := maxf(maxf(ab.length(), ac.length()), (ac - ab).length())
	var steps := maxi(ceili(longest / maxf(spacing, 0.000001)), 1)
	var area := ab.cross(ac).length() / 2.0 / (steps * (steps + 1) / 2.0)
	for u in steps:
		for v in steps - u:
			_samples.append(a + ab * ((u + 1.0 / 3.0) / steps) + ac * ((v + 1.0 / 3.0) / steps))
			_areas.append(area)


func _measure_feet() -> void:
	var feet: PackedVector3Array = []
	for sample in _samples:
		if sample.y < _floor + _height * FEET:
			feet.append(sample)
	if feet.is_empty():
		_front = _bounds.get_center()
		_back = _front
		return
	var area := AABB(feet[0], Vector3.ZERO)
	for foot in feet:
		area = area.expand(foot)
	_center_x = area.get_center().x
	_front = _get_foot(feet, area.get_center().z, INF)
	_back = _get_foot(feet, -INF, area.get_center().z)


# The middle of the two feet between these depths. X is how far they are from
# the middle of the body.
func _get_foot(feet: PackedVector3Array, from: float, to: float) -> Vector3:
	var nearest := INF
	var furthest := -INF
	var side := 0.0
	var count := 0
	for foot in feet:
		if foot.z >= from and foot.z <= to:
			nearest = minf(nearest, foot.z)
			furthest = maxf(furthest, foot.z)
			side += absf(foot.x - _center_x)
			count += 1
	return Vector3(side / maxi(count, 1), _floor, (nearest + furthest) / 2.0)


func _place_body(places: Dictionary, profile: SkeletonProfile) -> void:
	var length := _front.z - _back.z
	places["Root"] = Vector3(_center_x, _floor, (_front.z + _back.z) / 2.0)
	places["Hips"] = _get_in_body(_back.z + length * 0.16, 0.25)
	places["Spine"] = _get_in_body(_back.z + length * 0.42, 0.25)
	places["Chest"] = _get_in_body(_back.z + length * 0.68, 0.25)
	var neck := _get_in_body(_front.z + length * 0.06, 0.4)

	var nose := _get_nose()
	var overhang := maxf(nose.z - neck.z, length * 0.1)
	var head := _get_in_body(nose.z - overhang * 0.4, 0.4)
	places["Nose"] = nose.lerp(head, 0.06)
	places["Head"] = head
	var jaw := _get_in_body(nose.z - overhang * 0.34, 0.75)
	places["Jaw"] = jaw
	var count := _count_chain(profile, "Neck")
	for i in count:
		places[get_chain_name("Neck", i)] = neck.lerp(head, float(i) / count)


func _place_face(places: Dictionary, side: String, sign_x: float) -> void:
	var head: Vector3 = places["Head"]
	var nose: Vector3 = places["Nose"]
	var length := nose.distance_to(head)
	var eye := head.lerp(nose, 0.4)
	var top := _get_slice(eye.z)
	eye.y = lerpf(eye.y, top.y, 0.5)
	eye.x += sign_x * _get_width(eye, length * 0.1) * 0.7
	places[side + "Eye"] = eye

	# The ear is the highest place of the head that is not in the middle.
	var tip := head + Vector3(0, length * 0.5, 0)
	var is_found := false
	for sample in _samples:
		var offset := (sample.x - _center_x) * sign_x
		if offset > length * 0.08 and absf(sample.z - head.z) < length * 0.6 and (not is_found or sample.y > tip.y):
			tip = sample
			is_found = true
	if not is_found:
		tip.x += sign_x * length * 0.2
	var base := head.lerp(tip, 0.5)
	base.x = lerpf(head.x, tip.x, 0.8)
	places[side + "Ear"] = base
	places[side + "EarTip"] = base.lerp(tip, 0.55)


func _place_tail(places: Dictionary, profile: SkeletonProfile) -> void:
	var length := _front.z - _back.z
	var base := _get_in_body(_back.z + length * 0.02, 0.2)
	var tail: PackedVector3Array = []
	var end := base
	for sample in _samples:
		if sample.z < base.z and _is_in_middle(sample):
			tail.append(sample)
			if sample.distance_to(base) > end.distance_to(base):
				end = sample
	var reach := end.distance_to(base)
	if reach < length * 0.12:
		end = base + Vector3(0, -0.7, -0.7) * length * 0.12
		reach = end.distance_to(base)
	var count := _count_chain(profile, "Tail")
	for i in count:
		# The middle of the tail at this distance from its start.
		var distance := reach * i / count
		var sum := Vector3.ZERO
		var found := 0
		for sample in tail:
			if absf(sample.distance_to(base) - distance) < reach * 0.04:
				sum += sample
				found += 1
		var place := base.lerp(end, float(i) / count)
		if i > 0 and found:
			place = sum / found
			place.x = _center_x
		places[get_chain_name("Tail", i)] = place


func _place_legs(places: Dictionary, side: String, sign_x: float) -> void:
	var length := _front.z - _back.z
	var back_height: float = _get_slice(_back.z + length * 0.5).y - _floor
	var front := "Front" + side
	var elbow := _get_in_leg(_front, back_height * 0.52, sign_x) - Vector3(0, 0, length * 0.02)
	var x := elbow.x
	places[front + "Shoulder"] = Vector3(lerpf(_center_x, x, 0.6), _floor + back_height * 0.88, _front.z - length * 0.08)
	places[front + "UpperLeg"] = Vector3(x, _floor + back_height * 0.7, _front.z + length * 0.03)
	places[front + "LowerLeg"] = elbow
	places[front + "Foot"] = _get_in_leg(_front, back_height * 0.2, sign_x)
	places[front + "Toes"] = _get_in_leg(_front, back_height * 0.05, sign_x)
	var back := "Back" + side
	var knee := _get_in_leg(_back, back_height * 0.56, sign_x) + Vector3(0, 0, length * 0.04)
	x = knee.x
	places[back + "UpperLeg"] = Vector3(x, _floor + back_height * 0.8, _back.z + length * 0.13)
	places[back + "LowerLeg"] = knee
	places[back + "Foot"] = _get_in_leg(_back, back_height * 0.29, sign_x)
	places[back + "Toes"] = _get_in_leg(_back, back_height * 0.05, sign_x)


# The middle of a leg at a height above the floor.
func _get_in_leg(foot: Vector3, height: float, sign_x: float) -> Vector3:
	var reach := (_front.z - _back.z) * 0.25
	var area := AABB()
	var is_first := true
	for sample in _samples:
		var side := (sample.x - _center_x) * sign_x
		# A hanging tail is between the legs.
		if absf(sample.y - _floor - height) < _height * 0.015 and absf(sample.z - foot.z) < reach and side > foot.x * 0.4:
			area = AABB(sample, Vector3.ZERO) if is_first else area.expand(sample)
			is_first = false
	if is_first:
		return Vector3(_center_x + foot.x * sign_x, _floor + height, foot.z)
	var middle := area.get_center()
	return Vector3(middle.x, _floor + height, middle.z)


func _get_nose() -> Vector3:
	var front := _bounds.position.z
	for sample in _samples:
		if _is_in_middle(sample):
			front = maxf(front, sample.z)
	var sum := Vector3.ZERO
	var count := 0
	for sample in _samples:
		if _is_in_middle(sample) and sample.z > front - _bounds.size.z * 0.01:
			sum += sample
			count += 1
	return Vector3(_center_x, sum.y / maxi(count, 1), front)


# A place in the middle of the body, [param depth] of the way from the back to
# the belly.
func _get_in_body(z: float, depth: float) -> Vector3:
	var slice := _get_slice(z)
	# Where the neck stands up, a slice runs along it instead of across.
	var thickness := minf(slice.y - slice.x, _height * 0.35)
	return Vector3(_center_x, slice.y - thickness * depth, z)


# The lowest and the highest place of the middle of the body.
func _get_slice(z: float) -> Vector2:
	var width := _bounds.size.z * 0.015
	while width < _bounds.size.z:
		var slice := Vector2(INF, -INF)
		for sample in _samples:
			if absf(sample.z - z) < width and _is_in_middle(sample):
				slice = Vector2(minf(slice.x, sample.y), maxf(slice.y, sample.y))
		if slice.y > slice.x:
			return slice
		width *= 2.0
	return Vector2(_floor, _floor + _height)


func _get_width(at: Vector3, reach: float) -> float:
	var width := 0.0
	for sample in _samples:
		if absf(sample.z - at.z) < reach and absf(sample.y - at.y) < reach:
			width = maxf(width, absf(sample.x - _center_x))
	return width


func _is_in_middle(sample: Vector3) -> bool:
	return absf(sample.x - _center_x) < maxf(_front.x, _back.x) * 0.3


# --- Chains ---


## The name of a bone in a chain with a variable length: Tail, Tail2, Tail3.
static func get_chain_name(first: String, i: int) -> String:
	return first if i == 0 else first + str(i + 1)


static func _count_chain(profile: SkeletonProfile, first: String) -> int:
	var count := 0
	while profile.find_bone(get_chain_name(first, count)) >= 0:
		count += 1
	return count


## A copy of the template with another number of bones in its neck or tail.
static func resize_chain(profile: SkeletonProfile, first: String, count: int) -> SkeletonProfile:
	var old_count := _count_chain(profile, first)
	var start := profile.find_bone(first)
	var last := get_chain_name(first, old_count - 1)
	var result: SkeletonProfile = profile.duplicate()
	result.bone_size = profile.bone_size - old_count + count
	var to := 0
	for from in profile.bone_size:
		if from > start and from < start + old_count:
			continue
		if from == start:
			for i in count:
				_copy_bone(profile, mini(start + i, start + old_count - 1), result, to)
				result.set_bone_name(to, get_chain_name(first, i))
				if i > 0:
					result.set_bone_parent(to, get_chain_name(first, i - 1))
				to += 1
			continue
		_copy_bone(profile, from, result, to)
		if profile.get_bone_parent(from) == last:
			result.set_bone_parent(to, get_chain_name(first, count - 1))
		to += 1
	return result


static func _copy_bone(source: SkeletonProfile, from: int, target: SkeletonProfile, to: int) -> void:
	target.set_bone_name(to, source.get_bone_name(from))
	target.set_bone_parent(to, source.get_bone_parent(from))
	target.set_tail_direction(to, source.get_tail_direction(from))
	target.set_bone_tail(to, source.get_bone_tail(from))
	target.set_reference_pose(to, source.get_reference_pose(from))
	target.set_group(to, source.get_group(from))
	target.set_required(to, source.is_required(from))
