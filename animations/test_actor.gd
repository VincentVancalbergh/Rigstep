class_name TestActor
extends Node3D
## A hidden skeleton with animations, which bends a rig along.
##
## The rig can have other proportions, and can stand with its arms down. Every
## marker in an animation is an example pose with that name.

# The bones of a person that have to point the same way as in the animation,
# whatever way they point at rest, and the bone they point to. Other bones only
# turn as far from their rest as in the animation, so a bent back stays bent.
const LIMBS := {
	UpperArm = "LowerArm", LowerArm = "Hand", Hand = "MiddleProximal",
	UpperLeg = "LowerLeg", LowerLeg = "Foot",
	ThumbMetacarpal = "ThumbProximal", ThumbProximal = "ThumbDistal", ThumbDistal = "",
	IndexProximal = "IndexIntermediate", IndexIntermediate = "IndexDistal", IndexDistal = "",
	MiddleProximal = "MiddleIntermediate", MiddleIntermediate = "MiddleDistal", MiddleDistal = "",
	RingProximal = "RingIntermediate", RingIntermediate = "RingDistal", RingDistal = "",
	LittleProximal = "LittleIntermediate", LittleIntermediate = "LittleDistal", LittleDistal = "",
}
# Animations that are not longer than this are only a pose, in seconds.
const STILL_LENGTH := 0.1
# The part of the smaller skeleton that has to be in the other one too. With
# less, some names are only the same by accident.
const ENOUGH_BONES := 0.5

## The animation that is playing or paused, or an empty text.
var animation := ""

var _rig: Rig
# For every bone of the rig: the one of the hidden skeleton, or -1.
var _sources: PackedInt32Array
# How to turn every bone of the rig from its rest to that of the hidden skeleton.
var _from_rest: Array[Basis] = []
# The hidden skeleton in world space, turned to look forward.
var _place: Transform3D
# The bone that moves the whole body, and how much more or less than in the
# animation.
var _center := -1
var _center_ratio := 1.0

@export var skeleton: Skeleton3D
@export var player: AnimationPlayer


func _ready() -> void:
	player.mixer_applied.connect(_bend_rig)


## The names of all animations.
func get_animations() -> PackedStringArray:
	var animations := PackedStringArray()
	for each in player.get_animation_list():
		# Some are only there for their pose. Godot calls the T-pose RESET.
		if player.get_animation(each).length > STILL_LENGTH and each != "RESET":
			animations.append(each)
	return animations


## The names of all example poses.
func get_poses() -> PackedStringArray:
	var poses := PackedStringArray()
	for each in player.get_animation_list():
		poses.append_array(player.get_animation(each).get_marker_names())
	poses.sort()
	return poses


## True when the rig has the same kind of skeleton.
func fits(rig: Rig) -> bool:
	return not _find_pairs(rig).is_empty()


## Puts the rig in an example pose.
func show_pose(rig: Rig, pose: String) -> void:
	for each in player.get_animation_list():
		if player.get_animation(each).has_marker(pose):
			show_moment(rig, each, player.get_animation(each).get_marker_time(pose))
			if each not in get_animations():
				animation = ""
			return


## Puts the rig in the pose at a moment of an animation, in seconds.
func show_moment(rig: Rig, wanted: String, time: float) -> void:
	play(rig, wanted)
	player.seek(time, true)
	player.pause()


## Plays an animation, from the moment that is showing when it is the same one.
func play(rig: Rig, wanted: String) -> void:
	_measure(rig)
	animation = wanted
	player.get_animation(wanted).loop_mode = Animation.LOOP_LINEAR
	player.play(wanted)


## Forgets the last animation.
func stop() -> void:
	player.stop(true)
	animation = ""


# Returns the bones that the rig and the hidden skeleton have in common, by name:
# first that of the rig, then that of the hidden skeleton.
func _find_pairs(rig: Rig) -> Dictionary:
	var names := PackedStringArray()
	for bone in skeleton.get_bone_count():
		names.append(skeleton.get_bone_name(bone))
	var rig_names := rig.get_bone_names()
	var here := BoneNames.find_person(rig_names)
	var there := BoneNames.find_person(names)
	if here.is_empty() != there.is_empty():
		return {}
	if here and not _is_standing(rig, here):
		return {}
	var pairs := {}
	for bone: String in here:
		if there.has(bone):
			pairs[bone] = Vector2i(here[bone], there[bone])
	var used := pairs.values().map(func(pair: Vector2i) -> int: return pair.x)
	here = BoneNames.find_plain(rig_names)
	there = BoneNames.find_plain(names)
	for bone: String in here:
		if there.has(bone) and here[bone] not in used:
			pairs[bone] = Vector2i(here[bone], there[bone])
	return pairs if pairs.size() >= minf(here.size(), there.size()) * ENOUGH_BONES else {}


# A person has to stand up and look forward.
func _is_standing(rig: Rig, bones: Dictionary) -> bool:
	var up := rig.joint_positions[bones.Head] - rig.joint_positions[bones.Hips]
	var left := rig.joint_positions[bones.LeftUpperLeg] - rig.joint_positions[bones.RightUpperLeg]
	return up.normalized().y > 0.7 and left.normalized().x > 0.7


# Compares the two skeletons. The rig can have changed since last time.
func _measure(rig: Rig) -> void:
	_rig = rig
	var pairs := _find_pairs(rig)
	_sources.resize(rig.get_bone_count())
	_sources.fill(-1)
	for pair: Vector2i in pairs.values():
		_sources[pair.x] = pair.y
	_place = skeleton.global_transform
	if pairs.has("LeftUpperLeg"):
		var left := _get_rest(pairs.LeftUpperLeg.y) - _get_rest(pairs.RightUpperLeg.y)
		_place = Transform3D(Basis(Vector3.UP, atan2(left.z, left.x))) * _place

	_from_rest.clear()
	for bone in rig.get_bone_count():
		_from_rest.append(Basis.IDENTITY)
	for bone: String in pairs:
		var part := BoneNames.get_part(bone)
		if not LIMBS.has(part):
			continue
		var next := bone.trim_suffix(part) + String(LIMBS[part])
		# The last bone of a finger goes on like the one before it.
		var turn := _from_rest[maxi(rig.get_bone_parent(pairs[bone].x), 0)]
		if LIMBS[part] and pairs.has(next):
			var here := rig.joint_positions[pairs[next].x] - rig.joint_positions[pairs[bone].x]
			var there := _get_rest(pairs[next].y) - _get_rest(pairs[bone].y)
			if not here.is_zero_approx() and not there.is_zero_approx():
				turn = Basis(Quaternion(here.normalized(), there.normalized()))
		_from_rest[pairs[bone].x] = turn
	_measure_center(pairs)


# The center moves as much more or less as the legs are longer or shorter, so the
# feet stay on the ground.
func _measure_center(pairs: Dictionary) -> void:
	var center: Variant = pairs.get("Hips", pairs.get("hips"))
	if center == null:
		for bone: String in pairs:
			if bone != "root" and (center == null or pairs[bone].x < center.x):
				center = pairs[bone]
	_center = center.x
	var here := 0.0
	var there := 0.0
	for pair: Vector2i in ([pairs.LeftFoot] if pairs.has("LeftFoot") else pairs.values()):
		here = maxf(here, _rig.joint_positions[center.x].y - _rig.joint_positions[pair.x].y)
		there = maxf(there, _get_rest(center.y).y - _get_rest(pair.y).y)
	_center_ratio = here / there if here > 0.0 and there > 0.0 else 1.0


# Where a joint of the hidden skeleton is at rest.
func _get_rest(bone: int) -> Vector3:
	return _place * skeleton.get_bone_global_rest(bone).origin


# The hidden skeleton has a new pose.
func _bend_rig() -> void:
	if animation == "" or _rig.get_bone_count() != _sources.size():
		return
	_rig.reset_bone_poses()
	for bone in _sources.size():
		var source := _sources[bone]
		if source < 0:
			continue
		var pose := _place * skeleton.get_bone_global_pose(source)
		var rest := _place * skeleton.get_bone_global_rest(source)
		var turn := pose.basis.orthonormalized() * rest.basis.orthonormalized().inverse() * _from_rest[bone]
		var at := _rig.get_bone_global_pose(bone).origin
		if bone == _center:
			at = _rig.joint_positions[bone] + (pose.origin - rest.origin) * _center_ratio
		_rig.set_bone_global_pose(bone, Transform3D(turn * _rig.get_bone_global_rest(bone).basis, at))
	_rig.update_joints()
