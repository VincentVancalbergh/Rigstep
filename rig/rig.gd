class_name Rig
extends Skeleton3D
## The skeleton being fitted to the model.
##
## The user places joints. The direction of every bone follows from the joint
## positions, starting from the pose in the [SkeletonProfile]. Only the roll of a
## bone, around its own length, is set separately.

signal joint_grabbed(joint: Joint)

## Added bones this close to the middle belong to both sides of the body, in
## heights of the model.
const CENTER_SIZE := 0.02
# These follow their parent completely. Automatic weights would make the eyes
# and the jaw pull at the whole face.
# The nose only marks where the head ends.
const UNWEIGHTED_BONES: Array[String] = ["root", "lefteye", "righteye", "jaw", "nose"]
# How names tell the left side from the right one, and whether that is always
# at the end of the name.
const SIDES := [["Left", "Right", false], ["left", "right", false], ["_l", "_r", true], ["_L", "_R", true], [".l", ".r", true], [".L", ".R", true]]


## All bones and their settings, to go back to later.
class Bones:
	var names := PackedStringArray()
	var parents := PackedInt32Array()
	var templates: Array[Transform3D] = []
	var positions := PackedVector3Array()
	var rolls := PackedFloat32Array()
	var reaches := PackedFloat32Array()


## Bone names, parents and T-pose to start from.
@export var profile: SkeletonProfile
@export var joint_scene: PackedScene

## Where every joint is while the skeleton is at rest.
var joint_positions: PackedVector3Array
## How far the user rolled every bone around its own length, in radians.
var bone_rolls: PackedFloat32Array
## How far automatic weights let every bone reach, where 1 is normal.
var bone_reaches: PackedFloat32Array

## True while the model uses the weights that came with the file. Those are kept
## when joints move, like weights that were painted by hand.
var keeps_weights := false
## Bones that automatic weights leave alone.
var unweighted_bones := {}

var _template: Array[Transform3D] = []
var _bounds: AABB
var _center_x := 0.0
var _has_profile := true
var _marked_bone := -1
# The bones of the template or the file come first. Those that the user added
# follow, and never change how the first ones point.
var _own_count := 0

@onready var joints: Node3D = $Joints
@onready var meshes: Node3D = $Meshes
@onready var roll_dot: MeshInstance3D = $RollDot


## Builds the skeleton from a template. Without [param positions] for its joints,
## it scales the template to the height of the model.
func create(bounds: AABB, template := profile, positions := PackedVector3Array()) -> void:
	clear()
	profile = template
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
	_own_count = get_bone_count()
	_skip_unweighted_names()
	if positions.is_empty():
		positions = _fit_template(bounds)
	else:
		_center_x = _find_center(positions)
	set_joint_positions(positions)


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
	_own_count = get_bone_count()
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
	bone_rolls.clear()
	bone_reaches.clear()
	mark_roll(-1)
	keeps_weights = false
	_has_profile = true
	_own_count = 0
	for joint in joints.get_children():
		joint.free()


func clear_skin() -> void:
	for mesh_instance in meshes.get_children():
		mesh_instance.free()


func get_bones() -> Bones:
	var bones := Bones.new()
	for bone in get_bone_count():
		bones.names.append(get_bone_name(bone))
		bones.parents.append(get_bone_parent(bone))
	bones.templates = _template.duplicate()
	bones.positions = joint_positions.duplicate()
	bones.rolls = bone_rolls.duplicate()
	bones.reaches = bone_reaches.duplicate()
	return bones


## Replaces the bones by those of [method get_bones]. The model has to be
## skinned again after this.
func set_bones(bones: Bones) -> void:
	clear_skin()
	mark_roll(-1)
	clear_bones()
	for joint in joints.get_children():
		joint.free()
	bone_rolls.clear()
	bone_reaches.clear()
	for bone in bones.names.size():
		add_bone(bones.names[bone])
		set_bone_parent(bone, bones.parents[bone])
		_add_joint(bone)
	_template = bones.templates.duplicate()
	bone_rolls = bones.rolls.duplicate()
	bone_reaches = bones.reaches.duplicate()
	set_joint_positions(bones.positions)


## True for a bone that did not come from the template or the file.
func is_added(bone: int) -> bool:
	return bone >= _own_count


## The length of the row of added bones that a bone is part of, or zero for a bone
## of the body.
func get_chain_length(bone: int) -> float:
	if not is_added(bone):
		return 0.0
	while is_added(get_bone_parent(bone)):
		bone = get_bone_parent(bone)
	var length := 0.0
	while bone >= 0:
		length += joint_positions[bone].distance_to(get_bone_end(bone))
		var children := _get_own_children(bone)
		bone = children[0] if children else -1
	return length


## Adds a row of bones to [param bones], for hair, a tail or a skirt. It runs
## along [param line], from the root to the tip. With [param mirror], a row in
## the middle becomes straight, and any other also comes on the other side of the
## body when [param has_model] finds the model there. Returns the name of the
## first bone.
func add_chain(bones: Bones, parent: int, chain_name: String, line: PackedVector3Array, count: int, mirror: bool, has_model: Callable) -> String:
	var points := _divide(line, count)
	var furthest := 0.0
	for point in points:
		furthest = maxf(furthest, absf(point.x - _center_x))
	var is_centered := mirror and furthest < _bounds.size.y * CENTER_SIZE
	if is_centered:
		for i in points.size():
			points[i].x = _center_x
	var side := ""
	var hits := 0
	for point in points:
		hits += int(has_model.call(mirror_position(point)))
	# A tail that curls to one side has nothing on the other.
	if mirror and not is_centered and hits > points.size() / 2 and absf(points[0].x - _center_x) > _bounds.size.y * CENTER_SIZE:
		side = "Left" if points[0].x > _center_x else "Right"
	var free_name := chain_name
	var number := 2
	while _has_chain(bones, free_name):
		free_name = chain_name + str(number)
		number += 1
	_add_row(bones, parent, side + free_name, points)
	if side:
		for i in points.size():
			points[i] = mirror_position(points[i])
		var twin := get_twin(parent)
		_add_row(bones, parent if twin < 0 else twin, ("Right" if side == "Left" else "Left") + free_name, points)
	return side + free_name + "_1"


## Leaves out added bones, with everything below them. Returns the new number of
## every bone that stays.
func remove_from(bones: Bones, removed: PackedInt32Array) -> Dictionary:
	var numbers := {}
	var old := get_bones()
	bones.names.clear()
	bones.parents.clear()
	bones.templates.clear()
	bones.positions.clear()
	bones.rolls.clear()
	bones.reaches.clear()
	for bone in old.names.size():
		var parent := old.parents[bone]
		if bone in removed or (parent >= 0 and not numbers.has(parent)):
			continue
		numbers[bone] = bones.names.size()
		bones.names.append(old.names[bone])
		bones.parents.append(numbers.get(parent, -1))
		bones.templates.append(old.templates[bone])
		bones.positions.append(old.positions[bone])
		bones.rolls.append(old.rolls[bone])
		bones.reaches.append(old.reaches[bone])
	return numbers


## Gives every bone a name.
func set_names(names: PackedStringArray) -> void:
	for bone in names.size():
		# Two bones can swap names, but never have the same one.
		set_bone_name(bone, "%d?" % bone)
	for bone in names.size():
		set_bone_name(bone, names[bone])
		get_joint(bone).name = names[bone]


func is_created() -> bool:
	return get_bone_count() > 0


func is_skinned() -> bool:
	return meshes.get_child_count() > 0


func get_joint(bone: int) -> Joint:
	return joints.get_child(bone)


func set_joint_positions(positions: PackedVector3Array) -> void:
	# A copy, so later changes do not end up in the undo history.
	joint_positions = positions.duplicate()
	_update_rests()


func set_bone_rolls(rolls: PackedFloat32Array) -> void:
	bone_rolls = rolls.duplicate()
	_update_rests()


func _update_rests() -> void:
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
		var twin_to := mirror_position(to)
		_shift(positions, twin, twin_to - positions[twin], alone)
	set_joint_positions(positions)


## Rolls a bone around its own length. Its child joints stay where they are.
func roll_bone(bone: int, angle: float, mirror: bool) -> void:
	var rolls := bone_rolls
	rolls[bone] = wrapf(rolls[bone] + angle, -PI, PI)
	var twin := get_twin(bone)
	if mirror and twin >= 0:
		rolls[twin] = -rolls[bone]
	set_bone_rolls(rolls)


func set_bone_reach(bone: int, reach: float, mirror: bool) -> void:
	bone_reaches[bone] = reach
	var twin := get_twin(bone)
	if mirror and twin >= 0:
		bone_reaches[twin] = reach


## Turns a joint in the current pose, together with everything below it.
func turn_joint(bone: int, axis: Vector3, angle: float, mirror: bool) -> void:
	_turn_pose(bone, Basis(axis, angle))
	var twin := get_twin(bone)
	if mirror and twin >= 0:
		_turn_pose(twin, Basis(Vector3(axis.x, -axis.y, -axis.z), angle))
	update_joints()


func get_pose() -> Array[Transform3D]:
	var pose: Array[Transform3D] = []
	for bone in get_bone_count():
		pose.append(get_bone_pose(bone))
	return pose


func set_pose(pose: Array[Transform3D]) -> void:
	for bone in get_bone_count():
		set_bone_pose(bone, pose[bone])
	update_joints()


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


func get_bone_names() -> PackedStringArray:
	var names := PackedStringArray()
	for bone in get_bone_count():
		names.append(get_bone_name(bone))
	return names


## The same bone on the other side of the body, or -1 for a bone in the middle.
func get_twin(bone: int) -> int:
	for twin_name in get_twin_names(get_bone_name(bone)):
		var twin := find_bone(twin_name)
		if twin >= 0:
			return twin
	return -1


## What a bone with this name can be called on the other side of the body.
func get_twin_names(bone_name: String) -> PackedStringArray:
	var names := PackedStringArray()
	for side: Array in SIDES:
		for i in 2:
			var here: String = side[i]
			var there: String = side[1 - i]
			var at := bone_name.rfind(here)
			if at < 0 or (side[2] and not bone_name.ends_with(here)):
				continue
			names.append(bone_name.left(at) + there + bone_name.substr(at + here.length()))
	return names


## Where a bone ends: at its child joints, or a bit further when it has none.
func get_bone_end(bone: int) -> Vector3:
	var start := joint_positions[bone]
	if _is_upright_head(bone):
		return Vector3(start.x, maxf(start.y, _bounds.end.y), start.z)
	if not _get_own_children(bone).is_empty():
		return _get_tail(bone, joint_positions)
	var parent := get_bone_parent(bone)
	if parent < 0:
		return start
	var before := start - joint_positions[parent]
	# The toes of an animal point forward, while its feet stand upright.
	if get_bone_name(bone).ends_with("Toes") and _has_nose():
		return start + get_bone_global_rest(bone).basis.y.normalized() * before.length() * 0.7
	# A row of added bones has equal parts.
	return start + before * (1.0 if is_added(bone) else 0.7)


## The same place on the other side of the body.
func mirror_position(at: Vector3) -> Vector3:
	return Vector3(2.0 * _center_x - at.x, at.y, at.z)


func is_posed() -> bool:
	for bone in get_bone_count():
		if not get_bone_pose(bone).is_equal_approx(get_bone_rest(bone)):
			return true
	return false


## Shows only the joint of [param bone] and the joints below it, up to
## [param depth] levels, or every joint when it is -1. Hidden joints cannot be
## grabbed.
func show_branch(bone: int, depth := 1000) -> void:
	for joint: Joint in joints.get_children():
		var ancestor := joint.bone
		var level := 0
		while ancestor >= 0 and ancestor != bone:
			ancestor = get_bone_parent(ancestor)
			level += 1
		joint.visible = ancestor == bone and (bone < 0 or level <= depth)
		joint.collision.disabled = not joint.visible
	update_joints()


## Shows a dot next to the joint of [param bone] that turns along when the bone
## rolls, or none when it is -1.
func mark_roll(bone: int) -> void:
	_marked_bone = bone
	roll_dot.visible = bone >= 0
	_place_roll_dot()


## Moves the handles to the current pose.
func update_joints() -> void:
	for joint: Joint in joints.get_children():
		joint.position = get_bone_global_pose(joint.bone).origin
		var parent := get_bone_parent(joint.bone)
		# The root has no visible bone: it only marks the origin.
		var has_line := parent >= 0 and get_bone_name(parent).to_lower() != "root" and get_joint(parent).visible
		joint.draw_bone_from(get_bone_global_pose(parent).origin if has_line else joint.position)
	_place_roll_dot()


func _place_roll_dot() -> void:
	if _marked_bone < 0:
		return
	var height := _bounds.size.y
	var radius := clampf(get_joint(_marked_bone).spacing * 0.6, height * 0.005, height * 0.06)
	var center := get_bone_global_pose(_marked_bone).origin
	roll_dot.position = center + get_bone_directions(_marked_bone).x * radius
	roll_dot.scale = Vector3.ONE * radius


## How a bone is turned in the current pose: Y runs along the bone, and X is the
## side that shows its roll.
func get_bone_directions(bone: int) -> Basis:
	var pose := get_bone_global_pose(bone)
	var rest := get_bone_global_rest(bone)
	var along := (pose.basis * rest.basis.inverse() * _get_axis(bone, rest.basis)).normalized()
	var side := pose.basis.x.slide(along)
	# Some skeletons have the X axis along the bone.
	if side.length() < 0.5:
		side = pose.basis.z.slide(along)
	side = side.normalized()
	return Basis(side, along, side.cross(along))


# Joints for [param count] bones of the same length along a line, and its end.
func _divide(line: PackedVector3Array, count: int) -> PackedVector3Array:
	var length := 0.0
	for i in range(1, line.size()):
		length += line[i - 1].distance_to(line[i])
	var points := PackedVector3Array([line[0]])
	var passed := 0.0
	for i in range(1, line.size()):
		var part := line[i - 1].distance_to(line[i])
		while points.size() < count and part > 0.0 and passed + part >= length * points.size() / count:
			points.append(line[i - 1].lerp(line[i], (length * points.size() / count - passed) / part))
		passed += part
	points.append(line[-1])
	return points


func _has_chain(bones: Bones, chain_name: String) -> bool:
	for side: String in ["", "Left", "Right"]:
		if bones.names.has(side + chain_name + "_1"):
			return true
	return false


# The last point is where the last bone ends.
func _add_row(bones: Bones, parent: int, row_name: String, points: PackedVector3Array) -> void:
	var along := Basis.IDENTITY
	for i in points.size() - 1:
		var direction := points[i].direction_to(points[i + 1])
		if direction:
			along = Basis(Quaternion(along.y, direction)) * along
		var bone := bones.names.size()
		bones.names.append("%s_%d" % [row_name, i + 1])
		bones.parents.append(parent)
		bones.templates.append(Transform3D(along, points[i]))
		bones.positions.append(points[i])
		bones.rolls.append(0.0)
		bones.reaches.append(1.0)
		parent = bone


# The children that decide which way a bone points.
func _get_own_children(bone: int) -> PackedInt32Array:
	var children := PackedInt32Array()
	for child in get_bone_children(bone):
		if is_added(child) == is_added(bone):
			children.append(child)
	# When a row splits, the first one is the row itself.
	return children.slice(0, 1) if is_added(bone) else children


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
	bone_rolls.append(0.0)
	bone_reaches.append(1.0)


func _turn_pose(bone: int, turn: Basis) -> void:
	var pose := get_bone_global_pose(bone)
	set_bone_global_pose(bone, Transform3D(turn * pose.basis, pose.origin))


# The head of a person points up. That of an animal points at its nose.
func _is_upright_head(bone: int) -> bool:
	return get_bone_name(bone).to_lower().ends_with("head") and _find_nose(bone) < 0


func _find_nose(head: int) -> int:
	for child in get_bone_children(head):
		if get_bone_name(child).to_lower() == "nose":
			return child
	return -1


func _has_nose() -> bool:
	return find_bone("Nose") >= 0


# The direction a bone runs in, given its [param basis] at rest.
func _get_axis(bone: int, basis_at_rest: Basis) -> Vector3:
	var axis := Vector3.ZERO
	if _is_upright_head(bone):
		axis = Vector3.UP
	elif not _get_own_children(bone).is_empty():
		axis = _get_tail(bone, joint_positions) - joint_positions[bone]
	elif (not _has_profile or is_added(bone)) and get_bone_parent(bone) >= 0:
		axis = joint_positions[bone] - joint_positions[get_bone_parent(bone)]
	# In the profile, the Y axis runs along the bone.
	return basis_at_rest.y.normalized() if axis.is_zero_approx() else axis.normalized()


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
		if _is_upright_head(i):
			# The eyes and the jaw do not decide which way the head points.
			turn = Basis.IDENTITY
		elif parent >= 0 and not _get_own_children(i).is_empty():
			var before := _get_tail(i, template_positions) - template_positions[i]
			var after := _get_tail(i, joint_positions) - joint_positions[i]
			if not before.is_zero_approx() and not after.is_zero_approx():
				turn = Basis(Quaternion(before.normalized(), after.normalized()))
		turns.append(turn)
		var unrolled := turn * _template[i].basis
		var roll := Basis(_get_axis(i, unrolled), bone_rolls[i])
		rests.append(Transform3D(roll * unrolled, joint_positions[i]))
	return rests


func _get_tail(bone: int, positions: PackedVector3Array) -> Vector3:
	var nose := _find_nose(bone)
	if nose >= 0:
		return positions[nose]
	if _has_profile and not is_added(bone) and profile.get_tail_direction(bone) == SkeletonProfile.TAIL_DIRECTION_SPECIFIC_CHILD:
		return positions[profile.find_bone(profile.get_bone_tail(bone))]
	var children := _get_own_children(bone)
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
		joint.spacing = nearest
		joint.set_radius(clampf(nearest * 0.25, height * 0.002, height * 0.012))
