class_name HumanoidFit
extends RefCounted
## Finds where the joints of a person go, from the shape of the model.
##
## The arms, legs and fingers are followed from their tips, so their pose does
## not matter. The joints between those follow from the usual proportions. The
## user can drag joints from there.

## Lengths are in heights of the model, unless they are a part of something.
const ANKLE_HEIGHT := 0.05
const HIP_HEIGHT := 0.535
## A tail is at least this long. Shorter ones look too much like cloth.
const TAIL_LENGTH := 0.3
## A tail is at least this many times longer than it is wide, from its middle to
## its surface. Cloth is wider.
const TAIL_SLENDERNESS := 12.0
## A thumb reaches no further than this part of the hand.
const THUMB_REACH := 0.72
const FINGERS: Array[String] = ["Thumb", "Index", "Middle", "Ring", "Little"]
const FINGER_JOINTS: Array[String] = ["Proximal", "Intermediate", "Distal"]


class Arm:
	var branch: BodyBranches.Branch
	var path: BodyBranches.Path
	## How far the shoulder is above the place where the arm leaves the body.
	var extra := 0.0
	var wrist_length: float
	var shoulder: Vector3
	var elbow: Vector3
	var wrist: Vector3


class Leg:
	var path: BodyBranches.Path
	var hip: Vector3
	var knee: Vector3
	var ankle: Vector3
	var toes: Vector3


var _mesh: MeshPoints
var _branches: BodyBranches
var _bounds: AABB
var _height: float
var _center := Vector3.ZERO


func _init(mesh: MeshPoints) -> void:
	_mesh = mesh
	_branches = BodyBranches.new(mesh)
	if mesh.points.is_empty():
		return
	_bounds = AABB(mesh.points[0], Vector3.ZERO)
	for point in mesh.points:
		_bounds = _bounds.expand(point)
	_height = _bounds.size.y
	_center = _bounds.get_center()


## How far the model has to turn around Y to face forward (+Z), in radians: a
## number of quarter turns. The feet show which way it faces.
func find_turn() -> float:
	var direction := Vector3.ZERO
	for limb in _branches.limbs:
		if _is_leg(limb):
			direction += _branches.get_tip(limb) - _get_at_height(_branches.trace(limb), ANKLE_HEIGHT)
	direction.y = 0.0
	if direction.length() < _height * 0.03:
		return 0.0
	return roundf(-atan2(direction.x, direction.z) / (PI / 2.0)) * PI / 2.0


## Where every joint of [param profile] goes, for a model that faces forward.
## Empty when the model has no arms and legs that can be followed.
func get_positions(profile: SkeletonProfile) -> PackedVector3Array:
	var legs := _find_pair(_is_leg, 1.0)
	if legs.is_empty():
		return PackedVector3Array()
	_center = (_branches.get_tip(legs[0]) + _branches.get_tip(legs[1])) / 2.0
	var hands := _find_pair(_is_arm, HIP_HEIGHT)
	if hands.is_empty():
		return PackedVector3Array()
	_center.x = (_center.x + (_branches.get_tip(hands[0]).x + _branches.get_tip(hands[1]).x) / 2.0) / 2.0
	var arms: Array[Arm] = [_find_arm(hands[0]), _find_arm(hands[1])]
	var extra := (arms[0].extra + arms[1].extra) / 2.0
	for arm in arms:
		arm.shoulder.y += extra
		arm.elbow = arm.path.sample(_find_bend(arm.path, -extra, arm.wrist_length, 0.5))
	var shoulder_height := (arms[0].shoulder.y + arms[1].shoulder.y) / 2.0
	var arm_length := arms[0].shoulder.distance_to(arms[0].elbow) + arms[0].elbow.distance_to(arms[0].wrist)

	var all_legs: Array[Leg] = []
	for branch in legs:
		all_legs.append(_find_leg(branch, shoulder_height - arm_length * 0.95))

	var places := {}
	var hip_height := (all_legs[0].hip.y + all_legs[1].hip.y) / 2.0
	for i in 2:
		var side := "Left" if i == 0 else "Right"
		var leg := all_legs[i]
		# The hips are level, unless the model clearly stands crooked.
		if absf(leg.hip.y - hip_height) < _height * 0.02:
			leg.hip.y = hip_height
		places[side + "UpperLeg"] = leg.hip
		places[side + "LowerLeg"] = leg.knee
		places[side + "Foot"] = leg.ankle
		places[side + "Toes"] = leg.toes
		places[side + "UpperArm"] = arms[i].shoulder
		places[side + "LowerArm"] = arms[i].elbow
		places[side + "Hand"] = arms[i].wrist
		_place_fingers(places, side, arms[i], profile)
	_place_body(places, hip_height, shoulder_height)
	var positions := PackedVector3Array()
	for i in profile.bone_size:
		positions.append(places[String(profile.get_bone_name(i))])
	return positions


## The middle of the tail, from where it leaves the body to its tip. Empty when
## there is none, or when it cannot be told from a piece of cloth.
func find_tail(hips: Vector3) -> PackedVector3Array:
	var tail := _find_tail(hips)
	return _branches.trace(tail).points if tail else PackedVector3Array()


## The points of the mesh that belong to the arms, and to the tail when it
## [param has_tail].
func get_limb_points(hips: Vector3, has_tail: bool) -> Dictionary:
	var points := {}
	var limbs := _find_pair(_is_arm, HIP_HEIGHT)
	var tail := _find_tail(hips) if has_tail else null
	if tail and not limbs.has(tail):
		limbs.append(tail)
	for limb in limbs:
		points.merge(_branches.get_branch_points(limb))
	return points


func _find_tail(hips: Vector3) -> BodyBranches.Branch:
	var best: BodyBranches.Branch = null
	var longest := 0.0
	var legs := _find_pair(_is_leg, 1.0)
	if legs.is_empty():
		return null
	for limb in _branches.limbs:
		if legs.has(limb):
			continue
		var path := _branches.trace(limb)
		if path.get_length() > longest and _is_tail(path, hips):
			longest = path.get_length()
			best = limb
	return best


func _is_tail(path: BodyBranches.Path, hips: Vector3) -> bool:
	if path.get_length() < _height * TAIL_LENGTH:
		return false
	var start := (path.points[0] - hips) / _height
	if absf(start.x) > 0.08 or start.y < -0.25 or start.y > 0.15:
		return false
	var widths := path.widths.duplicate()
	widths.sort()
	if path.get_length() < widths[widths.size() / 2] * TAIL_SLENDERNESS:
		return false
	# Not the front of a loincloth.
	return path.sample(path.get_length() * 0.3).z < hips.z


# --- Limbs ---


func _is_leg(limb: BodyBranches.Branch) -> bool:
	return _get_height(_branches.get_tip(limb)) < 0.06 and limb.end - limb.start > _height * 0.2


func _is_arm(limb: BodyBranches.Branch) -> bool:
	var tip := _branches.get_tip(limb)
	var length := (limb.end - limb.start) / _height
	return _get_height(tip) > 0.25 and absf(tip.x - _center.x) > _height * 0.08 and length > 0.12 and length < 0.6


# The limb on the left and the one on the right that match best. Wings and the
# corners of a coat also come in pairs, but have no fingers.
func _find_pair(filter: Callable, usual_height: float) -> Array[BodyBranches.Branch]:
	var best: Array[BodyBranches.Branch] = []
	var best_score := INF
	for left in _branches.limbs:
		for right in _branches.limbs:
			var a := _branches.get_tip(left)
			var b := _branches.get_tip(right)
			if a.x <= b.x or not filter.call(left) or not filter.call(right):
				continue
			var score := absf(a.y - b.y) + absf(a.z - b.z) + absf((a.x + b.x) / 2.0 - _center.x)
			score /= _height
			if usual_height < 1.0:
				score += absf((left.end - left.start) / _height - 0.35) + absf((a.z + b.z) / 2.0 - _center.z) / _height
				score -= 0.1 * mini(left.fingers.size() + right.fingers.size(), 8)
			if score < best_score:
				best_score = score
				best = [left, right]
	return best


func _find_arm(branch: BodyBranches.Branch) -> Arm:
	var arm := Arm.new()
	arm.branch = branch
	arm.path = _branches.trace(branch)
	var length := arm.path.get_length()
	# The wrist is the thinnest place between the hand and the forearm.
	var wrist := length * 0.64
	var thinnest := INF
	for i in arm.path.points.size():
		var part := (length - arm.path.lengths[i]) / _height
		if part > 0.095 and part < 0.155 and arm.path.widths[i] < thinnest:
			thinnest = arm.path.widths[i]
			wrist = arm.path.lengths[i]
	arm.wrist_length = wrist
	arm.wrist = arm.path.sample(wrist)

	# A hanging arm leaves the body at the armpit, below its joint and a bit to
	# the outside. The joint is just below the top of the shoulder.
	arm.shoulder = arm.path.sample(0.0)
	var hanging := smoothstep(0.3, 0.8, (arm.shoulder - arm.path.sample(length * 0.25)).normalized().y)
	arm.shoulder.x = move_toward(arm.shoulder.x, _center.x, _height * 0.02 * hanging)
	arm.extra = maxf(_branches.get_room(arm.shoulder, Vector3.UP, _height * 0.2) - _height * 0.025, 0.0) * hanging
	return arm


func _find_leg(branch: BodyBranches.Branch, usual_hip: float) -> Leg:
	var leg := Leg.new()
	leg.path = _branches.trace(branch)
	leg.ankle = _get_at_height(leg.path, ANKLE_HEIGHT)
	var tip := _branches.get_tip(branch)
	leg.toes = leg.ankle.lerp(tip, 0.6)
	leg.toes.y = _bounds.position.y + _height * 0.015
	var start := leg.path.sample(0.0)
	# Legs that start low come out of a skirt.
	var hip := start.y + _height * 0.018
	if _get_height(start) < 0.42:
		hip = usual_hip
	var thigh := _get_at_height(leg.path, lerpf(ANKLE_HEIGHT, _get_height(Vector3(0, hip, 0)), 0.8))
	leg.hip = Vector3(thigh.x, hip, thigh.z)
	leg.knee = _get_at_height(leg.path, lerpf(ANKLE_HEIGHT, _get_height(leg.hip), 0.515))
	return leg


# Where a path bends most around its middle, or a usual place when it is
# straight.
func _find_bend(path: BodyBranches.Path, from: float, to: float, usual: float) -> float:
	var length := to - from
	var best := lerpf(from, to, usual)
	var sharpest := deg_to_rad(25.0)
	for i in 21:
		var at := lerpf(from, to, usual + (i - 10) * 0.012)
		var middle := path.sample(at)
		var angle := (middle - path.sample(at - length * 0.3)).angle_to(path.sample(at + length * 0.3) - middle)
		if angle > sharpest:
			sharpest = angle
			best = at
	return best


func _get_height(at: Vector3) -> float:
	return (at.y - _bounds.position.y) / _height


# Where a leg passes a height. Coming from the hip, so not on top of the foot.
func _get_at_height(path: BodyBranches.Path, height: float) -> Vector3:
	var y := _bounds.position.y + height * _height
	for i in range(1, path.points.size()):
		if path.points[i].y <= y:
			if path.points[i - 1].y <= y:
				return Vector3(path.points[i].x, y, path.points[i].z)
			return path.points[i - 1].lerp(path.points[i], inverse_lerp(path.points[i - 1].y, path.points[i].y, y))
	return path.points[-1]


# --- Body ---


func _place_body(places: Dictionary, hips: float, shoulders: float) -> void:
	var torso := shoulders - hips
	var top := _bounds.end.y
	var depth: float = (places["LeftUpperLeg"].z + places["RightUpperLeg"].z) / 2.0
	var shoulder_depth: float = (places["LeftUpperArm"].z + places["RightUpperArm"].z) / 2.0
	var center: float = (places["LeftUpperLeg"].x + places["RightUpperLeg"].x + places["LeftUpperArm"].x + places["RightUpperArm"].x) / 4.0
	places["Root"] = Vector3(center, _bounds.position.y, depth)
	var parts := {Hips = -0.03, Spine = 0.2, Chest = 0.43, UpperChest = 0.7, Neck = 1.12}
	for bone: String in parts:
		var part: float = parts[bone]
		var place := Vector3(center, hips + torso * part, lerpf(depth, shoulder_depth, clampf(part, 0.0, 1.0)))
		if bone != "Hips":
			place.z = _branches.find_middle(place, _height * 0.1)
		places[bone] = place
	var neck: Vector3 = places["Neck"]
	var head := neck + Vector3(0, minf((top - neck.y) * 0.28, torso * 0.25), torso * 0.03)
	head.z = _branches.find_middle(head, _height * 0.1)
	places["Head"] = head
	# The hinge of the jaw is just in front of the ears. A halo or a plume makes
	# the head look taller, so the torso decides the height.
	places["Jaw"] = head + Vector3(0, minf((top - head.y) * 0.4, torso * 0.14), torso * 0.01)
	for side: Array in [["Left", 1.0], ["Right", -1.0]]:
		var shoulder: Vector3 = places[side[0] + "UpperArm"]
		places[side[0] + "Shoulder"] = Vector3(lerpf(center, shoulder.x, 0.2), hips + torso * 1.05, places["UpperChest"].z)
		var eye := Vector3(center + side[1] * (top - head.y) * 0.15, lerpf(head.y, top, 0.45), head.z)
		eye.z = _branches.find_front(eye, _height * 0.2) - (top - head.y) * 0.06
		places[side[0] + "Eye"] = eye


# --- Hands ---


func _place_fingers(places: Dictionary, side: String, arm: Arm, profile: SkeletonProfile) -> void:
	_place_usual_hand(places, side, arm, profile)
	var branch := arm.branch
	if branch.fingers.size() != 4:
		return
	var fingers: Array[BodyBranches.Branch] = branch.fingers.duplicate()
	var longest := BodyBranches.Branch.new()
	longest.tip = branch.tip
	longest.end = branch.end
	for finger in fingers:
		longest.start = maxf(longest.start, finger.start)
	fingers.append(longest)
	# The thumb leaves the hand first. The others follow in order from there.
	fingers.sort_custom(func(a: BodyBranches.Branch, b: BodyBranches.Branch) -> bool: return a.start < b.start)
	var thumb: BodyBranches.Branch = fingers.pop_front()
	var from := _branches.trace(thumb).sample(0.0)
	var bases := {}
	for finger in fingers:
		bases[finger] = _branches.trace(finger).sample(0.0)
	var middle := Vector3.ZERO
	for finger: BodyBranches.Branch in bases:
		middle += bases[finger] / 4.0
	var across := (middle - from).slide((middle - arm.wrist).normalized())
	fingers.sort_custom(func(a: BodyBranches.Branch, b: BodyBranches.Branch) -> bool: return bases[a].dot(across) < bases[b].dot(across))
	for i in 4:
		var path := _branches.trace(fingers[i])
		# The knuckle is below the skin between the fingers.
		var length := path.get_length() * 1.15
		for joint in 3:
			places[side + FINGERS[i + 1] + FINGER_JOINTS[joint]] = path.sample(path.get_length() - length * [1.0, 0.65, 0.35][joint])
	var path := _branches.trace(thumb)
	var length := path.get_length() * 1.75
	var joints: Array[String] = ["Metacarpal", "Proximal", "Distal"]
	for joint in 3:
		places[side + "Thumb" + joints[joint]] = path.sample(path.get_length() - length * [1.0, 0.67, 0.36][joint])


# Turns the hand of the template to where this hand points.
func _place_usual_hand(places: Dictionary, side: String, arm: Arm, profile: SkeletonProfile) -> void:
	var sign_x := 1.0 if side == "Left" else -1.0
	var tip := _branches.get_tip(arm.branch)
	var along := arm.wrist.direction_to(tip)
	# The thumb is at the front, whether the arm hangs or points sideways.
	var front := Vector3.BACK.slide(along).normalized()
	var thumb: BodyBranches.Branch = null
	for finger in arm.branch.fingers:
		if thumb == null or finger.start < thumb.start:
			thumb = finger
	if thumb:
		var offset := _branches.get_tip(thumb) - arm.wrist
		# When fingers are stuck together, this can be another finger.
		var is_thumb := offset.dot(along) < arm.wrist.distance_to(tip) * THUMB_REACH
		offset = offset.slide(along)
		if is_thumb and offset.length() > _height * 0.01:
			front = offset.normalized()
	var turn := Basis(along * sign_x, front.cross(along * sign_x).normalized(), front)
	var poses := {}
	for i in profile.bone_size:
		var parent := String(profile.get_bone_parent(i))
		poses[String(profile.get_bone_name(i))] = poses.get(parent, Transform3D.IDENTITY) * profile.get_reference_pose(i)
	var hand: Vector3 = poses[side + "Hand"].origin
	var last: Vector3 = poses[side + "MiddleDistal"].origin
	var size := arm.wrist.distance_to(tip) * 0.86 / hand.distance_to(last)
	for bone: String in poses:
		if bone.begins_with(side) and FINGERS.any(func(finger: String) -> bool: return bone.contains(finger)):
			places[bone] = arm.wrist + turn * (poses[bone].origin - hand) * size
