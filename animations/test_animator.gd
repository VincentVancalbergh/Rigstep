class_name TestAnimator
extends Node
## Bends a rig like the example animations.
##
## The animations play on a hidden skeleton in a T-pose. From there they are
## fitted to the rig, which can have other proportions and can stand with its
## arms down. Example poses are moments in the animations: every marker in an
## animation is a pose with that name.

# The bones that have to point the same way as in the animation, whatever way
# they point at rest, and the bone they point to. Other bones only turn as far
# from their rest as in the animation, so a bent back stays bent.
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
# A rig without these cannot be animated.
const NEEDED: Array[String] = ["Hips", "Head", "LeftUpperArm", "LeftLowerArm", "LeftHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperArm", "RightLowerArm", "RightHand", "RightUpperLeg", "RightLowerLeg", "RightFoot"]

# What Unreal Engine and Mixamo call the bones, in small letters. In bones with
# two sides, "?" is the side: "l" or "r" at the end for Unreal Engine, and
# "left" or "right" at the start for Mixamo.
const OTHER_NAMES := {
	Hips = ["pelvis"], Spine = ["spine_01"], Chest = ["spine_02", "spine1"], UpperChest = ["spine_03", "spine2"], Neck = ["neck_01"],
	Shoulder = ["clavicle_?"], UpperArm = ["upperarm_?", "?arm"], LowerArm = ["lowerarm_?", "?forearm"], Hand = ["hand_?"],
	UpperLeg = ["thigh_?", "?upleg"], LowerLeg = ["calf_?", "?leg"], Foot = ["foot_?"], Toes = ["ball_?", "?toebase"],
	ThumbMetacarpal = ["thumb_01_?", "?handthumb1"], ThumbProximal = ["thumb_02_?", "?handthumb2"], ThumbDistal = ["thumb_03_?", "?handthumb3"],
	IndexProximal = ["index_01_?", "?handindex1"], IndexIntermediate = ["index_02_?", "?handindex2"], IndexDistal = ["index_03_?", "?handindex3"],
	MiddleProximal = ["middle_01_?", "?handmiddle1"], MiddleIntermediate = ["middle_02_?", "?handmiddle2"], MiddleDistal = ["middle_03_?", "?handmiddle3"],
	RingProximal = ["ring_01_?", "?handring1"], RingIntermediate = ["ring_02_?", "?handring2"], RingDistal = ["ring_03_?", "?handring3"],
	LittleProximal = ["pinky_01_?", "?handpinky1"], LittleIntermediate = ["pinky_02_?", "?handpinky2"], LittleDistal = ["pinky_03_?", "?handpinky3"],
}

@export var rig: Rig
@export var profile: SkeletonProfile

# For every bone of the hidden skeleton: the bone of the rig, or -1.
var _rig_bones: PackedInt32Array
# How to turn the rig from its rest to the T-pose, for every bone of the hidden
# skeleton.
var _from_rest: Array[Basis] = []
var _animation := ""

@onready var player: AnimationPlayer = $Player
@onready var skeleton: Skeleton3D = $Skeleton


func _ready() -> void:
	for i in profile.bone_size:
		skeleton.add_bone(profile.get_bone_name(i))
		skeleton.set_bone_parent(i, profile.find_bone(profile.get_bone_parent(i)))
		skeleton.set_bone_rest(i, profile.get_reference_pose(i))
	skeleton.reset_bone_poses()


## The names of all example animations.
func get_animations() -> PackedStringArray:
	var animations := PackedStringArray()
	for animation in player.get_animation_list():
		# Some are only there for their pose.
		if player.get_animation(animation).length > STILL_LENGTH:
			animations.append(animation)
	return animations


## The names of all example poses.
func get_poses() -> PackedStringArray:
	var poses := PackedStringArray()
	for animation in player.get_animation_list():
		poses.append_array(player.get_animation(animation).get_marker_names())
	poses.sort()
	return poses


## False when the rig has no arms and legs like those of a person.
func can_animate() -> bool:
	var bones := _find_bones()
	for bone in NEEDED:
		if bones[profile.find_bone(bone)] < 0:
			return false
	# The model has to stand up and look forward.
	var place := func(bone: String) -> Vector3: return rig.joint_positions[bones[profile.find_bone(bone)]]
	var up: Vector3 = place.call("Head") - place.call("Hips")
	var left: Vector3 = place.call("LeftUpperLeg") - place.call("RightUpperLeg")
	return up.normalized().y > 0.7 and left.normalized().x > 0.7


## Puts the rig in an example pose.
func show_pose(pose: String) -> void:
	for animation in player.get_animation_list():
		if player.get_animation(animation).has_marker(pose):
			show_moment(animation, player.get_animation(animation).get_marker_time(pose))
			if not animation in get_animations():
				_animation = ""
			return


## Puts the rig in the pose at a moment of an animation, in seconds.
func show_moment(animation: String, time: float) -> void:
	_measure_rig()
	_animation = animation
	player.play(animation)
	player.seek(time, true)
	player.pause()


## Plays an animation, from the moment that is showing when it is the same one.
func play(animation: String) -> void:
	_measure_rig()
	_animation = animation
	player.play(animation)


func pause() -> void:
	player.pause()


## Forgets the last animation.
func stop() -> void:
	player.stop(true)
	_animation = ""


func is_playing() -> bool:
	return player.is_playing()


## The animation that is playing or paused, or an empty text.
func get_animation() -> String:
	return _animation


func get_time() -> float:
	return player.current_animation_position


func get_length() -> float:
	return player.current_animation_length


func get_length_of(animation: String) -> float:
	return player.get_animation(animation).length


# Compares the rig to the T-pose. The skeleton can have changed since last time.
func _measure_rig() -> void:
	_rig_bones = _find_bones()
	_from_rest.clear()
	for i in skeleton.get_bone_count():
		var bone_name := skeleton.get_bone_name(i)
		var part := bone_name.trim_prefix("Left").trim_prefix("Right")
		var turn := Basis.IDENTITY
		if LIMBS.has(part):
			var side := bone_name.trim_suffix(part)
			var next := skeleton.find_bone(side + LIMBS[part]) if LIMBS[part] else -1
			# The last bone of a finger goes on like the one before it.
			turn = _from_rest[skeleton.get_bone_parent(i)]
			if next >= 0 and _rig_bones[i] >= 0 and _rig_bones[next] >= 0:
				var here := rig.joint_positions[_rig_bones[next]] - rig.joint_positions[_rig_bones[i]]
				var there := skeleton.get_bone_global_rest(next).origin - skeleton.get_bone_global_rest(i).origin
				if not here.is_zero_approx():
					turn = Basis(Quaternion(here.normalized(), there.normalized()))
		_from_rest.append(turn)


func _find_bones() -> PackedInt32Array:
	var others := {}
	for bone in rig.get_bone_count():
		# Mixamo puts "mixamorig:" in front, sometimes with a number.
		var bone_name := rig.get_bone_name(bone).to_lower()
		if bone_name.begins_with("mixamorig"):
			bone_name = bone_name.trim_prefix("mixamorig").lstrip("0123456789:_")
		if not others.has(bone_name):
			others[bone_name] = bone
	var bones := PackedInt32Array()
	for i in profile.bone_size:
		var bone_name := String(profile.get_bone_name(i))
		var bone: int = others.get(bone_name.to_lower(), -1)
		var part := bone_name.trim_prefix("Left").trim_prefix("Right")
		var side := bone_name.trim_suffix(part).to_lower()
		for other: String in OTHER_NAMES.get(part, []):
			if bone < 0:
				bone = others.get(other.replace("?", side if other.begins_with("?") else side.left(1)), -1)
		bones.append(bone)
	return bones


# The hidden skeleton has a new pose.
func _on_player_mixer_applied() -> void:
	if _rig_bones.is_empty() or not rig.is_created():
		return
	rig.reset_bone_poses()
	for i in skeleton.get_bone_count():
		var bone := _rig_bones[i]
		if bone < 0:
			continue
		var pose := skeleton.get_bone_global_pose(i)
		var turn := pose.basis * skeleton.get_bone_global_rest(i).basis.inverse() * _from_rest[i]
		var place := rig.get_bone_global_pose(bone).origin
		if skeleton.get_bone_name(i) == "Hips":
			place += (pose.origin - skeleton.get_bone_global_rest(i).origin) * _get_leg_ratio()
		rig.set_bone_global_pose(bone, Transform3D(turn * rig.get_bone_global_rest(bone).basis, place))
	rig.update_joints()


# How long the legs are, compared to those of the hidden skeleton. The hips move
# as much more or less, so the feet stay on the ground.
func _get_leg_ratio() -> float:
	var hip := skeleton.find_bone("LeftUpperLeg")
	var foot := skeleton.find_bone("LeftFoot")
	var here := rig.joint_positions[_rig_bones[hip]].y - rig.joint_positions[_rig_bones[foot]].y
	var there := skeleton.get_bone_global_rest(hip).origin.y - skeleton.get_bone_global_rest(foot).origin.y
	return here / there
