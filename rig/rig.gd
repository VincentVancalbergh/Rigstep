class_name Rig
extends Skeleton3D
## The skeleton being fitted to the model.
##
## The user only places joints. The direction of every bone follows from the
## joint positions, starting from the pose in the [SkeletonProfile].

signal joint_grabbed(joint: Joint)

# These follow their parent completely. Automatic weights would make the eyes
# and the jaw pull at the whole face.
const UNWEIGHTED_BONES: Array[String] = ["root", "lefteye", "righteye", "jaw"]
# How names tell the left side from the right one, and whether that is always
# at the end of the name.
const SIDES := [["Left", "Right", false], ["left", "right", false], ["_l", "_r", true], ["_L", "_R", true], [".l", ".r", true], [".L", ".R", true]]

## Bone names, parents and T-pose to start from.
@export var profile: SkeletonProfile
@export var joint_scene: PackedScene

## Where every joint is while the skeleton is at rest.
var joint_positions: PackedVector3Array

## True while the model uses the weights that came with the file. Those are kept
## when joints move, like weights that were painted by hand.
var keeps_weights := false
## Bones that automatic weights leave alone.
var unweighted_bones := {}

var _template: Array[Transform3D] = []
var _bounds: AABB
var _center_x := 0.0
var _has_profile := true

@onready var joints: Node3D = $Joints
@onready var meshes: Node3D = $Meshes


## Builds the skeleton from the profile and scales it to the model.
func create(bounds: AABB) -> void:
	clear()
	_bounds = bounds
	_center_x = bounds.get_center().x
	for i in profile.bone_size:
		add_bone(profile.get_bone_name(i))
		var pose := profile.get_reference_pose(i)
		var parent := profile.find_bone(profile.get_bone_parent(i))
		if parent >= 0:
			set_bone_parent(i, parent)
			pose = _template[parent] * pose
		_template.append(pose)
		_add_joint(i)
	_skip_unweighted_names()
	set_joint_positions(_fit_template(bounds))


## Uses the skeleton that came with the model.
func create_from_source(source: SourceRig, bounds: AABB) -> void:
	clear()
	_bounds = bounds
	_has_profile = false
	var positions := PackedVector3Array()
	for i in source.bone_names.size():
		add_bone(source.bone_names[i])
		set_bone_parent(i, source.bone_parents[i])
		_template.append(source.bone_rests[i])
		positions.append(source.bone_rests[i].origin)
		_add_joint(i)
	_center_x = _find_center(positions)
	keeps_weights = source.has_weights
	if source.has_weights:
		var weighted := source.get_weighted_bones()
		for i in get_bone_count():
			if not weighted.has(i):
				unweighted_bones[i] = true
	else:
		_skip_unweighted_names()
	set_joint_positions(positions)


func clear() -> void:
	clear_skin()
	clear_bones()
	_template.clear()
	unweighted_bones.clear()
	keeps_weights = false
	_has_profile = true
	for joint in joints.get_children():
		joint.free()


func clear_skin() -> void:
	for mesh_instance in meshes.get_children():
		mesh_instance.free()


func is_created() -> bool:
	return get_bone_count() > 0


func is_skinned() -> bool:
	return meshes.get_child_count() > 0


func get_joint(bone: int) -> Joint:
	return joints.get_child(bone)


func set_joint_positions(positions: PackedVector3Array) -> void:
	joint_positions = positions
	var rests := _get_rests()
	for i in get_bone_count():
		var parent := get_bone_parent(i)
		set_bone_rest(i, rests[i] if parent < 0 else rests[parent].affine_inverse() * rests[i])
	reset_bone_poses()
	_update_joint_sizes()
	update_joints()


## Moves a joint. Its child joints come along, unless [param alone] is set.
func move_joint(bone: int, to: Vector3, mirror: bool, alone := false) -> void:
	var positions := joint_positions
	var twin := get_twin(bone)
	var is_centered := absf(positions[bone].x - _center_x) < _bounds.size.y * 0.01
	if mirror and twin < 0 and is_centered:
		to.x = positions[bone].x
	_shift(positions, bone, to - positions[bone], alone)
	if mirror and twin >= 0:
		var twin_to := Vector3(2.0 * _center_x - to.x, to.y, to.z)
		_shift(positions, twin, twin_to - positions[twin], alone)
	set_joint_positions(positions)


## Turns the parent bone so the joint points at [param target].
func pose_joint(bone: int, target: Vector3) -> void:
	var parent := get_bone_parent(bone)
	if parent < 0:
		return
	var pose := get_bone_global_pose(parent)
	var from := get_bone_global_pose(bone).origin - pose.origin
	var to := target - pose.origin
	if from.is_zero_approx() or to.is_zero_approx():
		return
	var turn := Basis(Quaternion(from.normalized(), to.normalized()))
	set_bone_global_pose(parent, Transform3D(turn * pose.basis, pose.origin))
	update_joints()


func reset_pose() -> void:
	reset_bone_poses()
	update_joints()


## The same bone on the other side of the body, or -1 for a bone in the middle.
func get_twin(bone: int) -> int:
	var bone_name := get_bone_name(bone)
	for side: Array in SIDES:
		for i in 2:
			var here: String = side[i]
			var there: String = side[1 - i]
			var at := bone_name.rfind(here)
			if at < 0 or (side[2] and not bone_name.ends_with(here)):
				continue
			var twin := find_bone(bone_name.left(at) + there + bone_name.substr(at + here.length()))
			if twin >= 0:
				return twin
	return -1


## Where a bone ends: at its child joints, or a bit further when it has none.
func get_bone_end(bone: int) -> Vector3:
	var start := joint_positions[bone]
	if get_bone_name(bone).to_lower().ends_with("head"):
		return Vector3(start.x, maxf(start.y, _bounds.end.y), start.z)
	if not get_bone_children(bone).is_empty():
		return _get_tail(bone, joint_positions)
	var parent := get_bone_parent(bone)
	return start if parent < 0 else start + (start - joint_positions[parent]) * 0.7


## Shows only the joint of [param bone] and all joints below it, or every joint
## when it is -1. Hidden joints cannot be grabbed.
func show_branch(bone: int) -> void:
	for joint: Joint in joints.get_children():
		var ancestor := joint.bone
		while ancestor >= 0 and ancestor != bone:
			ancestor = get_bone_parent(ancestor)
		joint.visible = ancestor == bone
	update_joints()


## Moves the handles to the current pose.
func update_joints() -> void:
	for joint: Joint in joints.get_children():
		joint.position = get_bone_global_pose(joint.bone).origin
		var parent := get_bone_parent(joint.bone)
		# The root has no visible bone: it only marks the origin.
		var has_line := parent >= 0 and get_bone_name(parent).to_lower() != "root" and get_joint(parent).visible
		joint.draw_bone_from(get_bone_global_pose(parent).origin if has_line else joint.position)


func _skip_unweighted_names() -> void:
	for i in get_bone_count():
		if get_bone_name(i).to_lower() in UNWEIGHTED_BONES:
			unweighted_bones[i] = true


# The middle between the left and right joints. The bounds of the model are no
# guide here: a sword in one hand moves their center.
func _find_center(positions: PackedVector3Array) -> float:
	var sum := 0.0
	var count := 0
	for bone in get_bone_count():
		var twin := get_twin(bone)
		if twin >= 0:
			sum += (positions[bone].x + positions[twin].x) / 2.0
			count += 1
	return sum / count if count else _bounds.get_center().x


func _add_joint(bone: int) -> void:
	var joint: Joint = joint_scene.instantiate()
	joint.name = get_bone_name(bone)
	joint.bone = bone
	joints.add_child(joint)
	joint.grabbed.connect(joint_grabbed.emit)


func _shift(positions: PackedVector3Array, bone: int, offset: Vector3, alone: bool) -> void:
	positions[bone] += offset
	if not alone:
		for child in get_bone_children(bone):
			_shift(positions, child, offset, false)


func _fit_template(bounds: AABB) -> PackedVector3Array:
	# The profile puts the ankles on the ground and the eyes near the top.
	const TEMPLATE_HEIGHT := 1.5
	const ANKLE_HEIGHT := 0.045
	var floor_center := bounds.get_center()
	floor_center.y = bounds.position.y
	var fit := bounds.size.y * (1.0 - ANKLE_HEIGHT) / TEMPLATE_HEIGHT
	var positions := PackedVector3Array()
	for i in _template.size():
		var lift := 0.0 if get_bone_parent(i) < 0 else bounds.size.y * ANKLE_HEIGHT
		positions.append(floor_center + _template[i].origin * fit + Vector3.UP * lift)
	return positions


# Turns every bone of the template from its old direction to its new one.
func _get_rests() -> Array[Transform3D]:
	var template_positions := PackedVector3Array()
	for pose in _template:
		template_positions.append(pose.origin)
	var turns: Array[Basis] = []
	var rests: Array[Transform3D] = []
	for i in get_bone_count():
		var parent := get_bone_parent(i)
		var turn := Basis.IDENTITY if parent < 0 else turns[parent]
		if parent >= 0 and not get_bone_children(i).is_empty():
			var before := _get_tail(i, template_positions) - template_positions[i]
			var after := _get_tail(i, joint_positions) - joint_positions[i]
			if not before.is_zero_approx() and not after.is_zero_approx():
				turn = Basis(Quaternion(before.normalized(), after.normalized()))
		turns.append(turn)
		rests.append(Transform3D(turn * _template[i].basis, joint_positions[i]))
	return rests


func _get_tail(bone: int, positions: PackedVector3Array) -> Vector3:
	if _has_profile and profile.get_tail_direction(bone) == SkeletonProfile.TAIL_DIRECTION_SPECIFIC_CHILD:
		return positions[profile.find_bone(profile.get_bone_tail(bone))]
	var children := get_bone_children(bone)
	if children.is_empty():
		return positions[bone]
	var sum := Vector3.ZERO
	for child in children:
		sum += positions[child]
	return sum / children.size()


func _update_joint_sizes() -> void:
	var height := _bounds.size.y
	for joint: Joint in joints.get_children():
		var nearest := INF
		for other in joint_positions.size():
			if other != joint.bone:
				nearest = minf(nearest, joint_positions[joint.bone].distance_to(joint_positions[other]))
		joint.set_radius(clampf(nearest * 0.25, height * 0.002, height * 0.012))
