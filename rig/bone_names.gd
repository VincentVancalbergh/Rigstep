class_name BoneNames
extends RefCounted
## Knows what other programs call the bones of a person.

## Without these, a skeleton is not that of a person.
const NEEDED: Array[String] = ["Hips", "Head", "LeftUpperArm", "LeftLowerArm", "LeftHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperArm", "RightLowerArm", "RightHand", "RightUpperLeg", "RightLowerLeg", "RightFoot"]

# What Unreal Engine and Mixamo call the bones, in small letters. In bones with
# two sides, "?" is the side: "l" or "r" at the end for Unreal Engine, and
# "left" or "right" at the start for Mixamo.
const OTHERS := {
	Hips = ["pelvis"], Spine = ["spine_01"], Chest = ["spine_02", "spine1"], UpperChest = ["spine_03", "spine2"], Neck = ["neck_01"],
	Shoulder = ["clavicle_?"], UpperArm = ["upperarm_?", "?arm"], LowerArm = ["lowerarm_?", "?forearm"], Hand = ["hand_?"],
	UpperLeg = ["thigh_?", "?upleg"], LowerLeg = ["calf_?", "?leg"], Foot = ["foot_?"], Toes = ["ball_?", "?toebase"],
	ThumbMetacarpal = ["thumb_01_?", "?handthumb1"], ThumbProximal = ["thumb_02_?", "?handthumb2"], ThumbDistal = ["thumb_03_?", "?handthumb3"],
	IndexProximal = ["index_01_?", "?handindex1"], IndexIntermediate = ["index_02_?", "?handindex2"], IndexDistal = ["index_03_?", "?handindex3"],
	MiddleProximal = ["middle_01_?", "?handmiddle1"], MiddleIntermediate = ["middle_02_?", "?handmiddle2"], MiddleDistal = ["middle_03_?", "?handmiddle3"],
	RingProximal = ["ring_01_?", "?handring1"], RingIntermediate = ["ring_02_?", "?handring2"], RingDistal = ["ring_03_?", "?handring3"],
	LittleProximal = ["pinky_01_?", "?handpinky1"], LittleIntermediate = ["pinky_02_?", "?handpinky2"], LittleDistal = ["pinky_03_?", "?handpinky3"],
}


## Returns the number of every bone by its name in Godot's skeleton for persons,
## such as LeftUpperArm. It is empty when this is not the skeleton of a person.
static func find_person(names: PackedStringArray) -> Dictionary:
	var plain := find_plain(names)
	var profile := SkeletonProfileHumanoid.new()
	var bones := {}
	for i in profile.bone_size:
		var bone_name := String(profile.get_bone_name(i))
		var bone: int = plain.get(bone_name.to_lower(), -1)
		var part := get_part(bone_name)
		var side := bone_name.trim_suffix(part).to_lower()
		for other: String in OTHERS.get(part, []):
			if bone < 0:
				bone = plain.get(other.replace("?", side if other.begins_with("?") else side.left(1)), -1)
		if bone >= 0:
			bones[bone_name] = bone
	return bones if NEEDED.all(func(bone: String) -> bool: return bones.has(bone)) else {}


## Returns the number of every bone by its own name, without what programs add or
## change in names.
static func find_plain(names: PackedStringArray) -> Dictionary:
	var bones := {}
	for i in names.size():
		var plain := names[i].to_lower().get_slice(":", names[i].get_slice_count(":") - 1).replace(".", "_")
		# Mixamo puts "mixamorig:" in front, sometimes with a number.
		if plain.begins_with("mixamorig"):
			plain = plain.trim_prefix("mixamorig").lstrip("0123456789_")
		if not bones.has(plain):
			bones[plain] = i
	return bones


## The name without the side, such as UpperArm.
static func get_part(bone_name: String) -> String:
	return bone_name.trim_prefix("Left").trim_prefix("Right")
