class_name FileSkeleton
extends RefCounted
## A skeleton from another file, to fit to the model.
##
## The joints of a person, or of an animal from Rigstep, go to where the model
## has them. Other bones, such as those that twist an arm, stay at the same part
## of the way between those. Any other skeleton only gets the size of the model.

const ANIMAL_BONES: Array[String] = ["hips", "head", "nose", "frontleftupperleg", "frontleftfoot", "backleftupperleg", "backleftfoot", "frontrightupperleg", "backrightupperleg"]

## Its bones at their place in the file.
var source := SourceRig.new()

# The size of the character in the file.
var _bounds: AABB
# The bones of Rigstep's own skeletons, by their names there.
var _known := {}
var _is_animal := false


## Returns null when the scene has no skeleton. The scene has to be in the tree,
## and can be freed after this.
static func create(scene: Node) -> FileSkeleton:
	var result := FileSkeleton.new()
	for skeleton: Skeleton3D in scene.find_children("*", "Skeleton3D", true, false):
		skeleton.reset_bone_poses()
		result.source.add_skeleton(skeleton)
	if result.source.bone_names.is_empty():
		return null
	result._measure(scene)
	result._find_known()
	return result


func is_person() -> bool:
	return not _known.is_empty() and not _is_animal


func is_animal() -> bool:
	return _is_animal


## The skeleton of Rigstep with the same joints, to fit to the model. It is null
## when there is none.
func get_profile(options: SkeletonOptions) -> SkeletonProfile:
	if is_person():
		return options.humanoid
	if not is_animal():
		return null
	var count := func(part: String) -> int: return Array(source.bone_names).filter(func(bone: String) -> bool: return bone.trim_prefix(part).lstrip("0123456789").is_empty()).size()
	return QuadrupedFit.resize_chain(QuadrupedFit.resize_chain(options.quadruped, "Neck", maxi(count.call("Neck"), 1)), "Tail", count.call("Tail"))


## Returns the skeleton at the size of the model.
func create_source(model_bounds: AABB) -> SourceRig:
	var size := model_bounds.size.y / _bounds.size.y if _bounds.size.y > 0.0 else 1.0
	var from := _bounds.get_center() * Vector3(1, 0, 1) + Vector3(0, _bounds.position.y, 0)
	var to := model_bounds.get_center() * Vector3(1, 0, 1) + Vector3(0, model_bounds.position.y, 0)
	var result := SourceRig.new()
	result.bone_names = source.bone_names.duplicate()
	result.bone_parents = source.bone_parents.duplicate()
	for rest in source.bone_rests:
		result.bone_rests.append(Transform3D(rest.basis, to + (rest.origin - from) * size))
	return result


## Moves the joints to those of the [param profile], and the bones between them
## along. Returns the place of every joint.
func fit(sized: SourceRig, profile: SkeletonProfile, places: PackedVector3Array) -> PackedVector3Array:
	var anchors := {}
	for i in profile.bone_size:
		if _known.has(String(profile.get_bone_name(i))):
			anchors[_known[String(profile.get_bone_name(i))]] = places[i]
	var children: Array[PackedInt32Array] = []
	for bone in sized.bone_names.size():
		children.append(PackedInt32Array())
		if sized.bone_parents[bone] >= 0:
			children[sized.bone_parents[bone]].append(bone)
	var positions := PackedVector3Array()
	# How far the bones below every joint are turned and resized.
	var changes: Array[Basis] = []
	for bone in sized.bone_names.size():
		var parent := sized.bone_parents[bone]
		var old := sized.bone_rests[bone].origin
		var change := Basis.IDENTITY if parent < 0 else changes[parent]
		if anchors.has(bone):
			positions.append(anchors[bone])
		elif parent < 0:
			positions.append(old)
		else:
			positions.append(positions[parent] + change * (old - sized.bone_rests[parent].origin))
		var next := _find_anchor(bone, children, anchors)
		if anchors.has(bone) and next >= 0:
			var before := sized.bone_rests[next].origin - old
			var after: Vector3 = anchors[next] - positions[bone]
			if not before.is_zero_approx() and not after.is_zero_approx():
				change = Basis(Quaternion(before.normalized(), after.normalized())).scaled(Vector3.ONE * after.length() / before.length())
		changes.append(change)
	return positions


## The bones that do not move the character in the file, such as those that control
## others. A bone of the body can be needed here.
func get_unweighted_bones() -> PackedInt32Array:
	var bones := PackedInt32Array()
	if source.has_weights:
		var weighted := source.get_weighted_bones()
		for bone in source.bone_names.size():
			if not weighted.has(bone) and bone not in _known.values():
				bones.append(bone)
	return bones


# The nearest joint below a bone that has a place on the model.
func _find_anchor(bone: int, children: Array[PackedInt32Array], anchors: Dictionary) -> int:
	var waiting := Array(children[bone])
	while not waiting.is_empty():
		var next: int = waiting.pop_front()
		if anchors.has(next):
			return next
		waiting.append_array(Array(children[next]))
	return -1


func _find_known() -> void:
	_known = BoneNames.find_person(source.bone_names)
	if _known:
		return
	var plain := BoneNames.find_plain(source.bone_names)
	_is_animal = ANIMAL_BONES.all(func(bone: String) -> bool: return plain.has(bone))
	if _is_animal:
		for i in source.bone_names.size():
			_known[source.bone_names[i]] = i


func _measure(scene: Node) -> void:
	_bounds = AABB(source.bone_rests[0].origin, Vector3.ZERO)
	for rest in source.bone_rests:
		_bounds = _bounds.expand(rest.origin)
	var meshes := scene.find_children("*", "MeshInstance3D", true, false)
	if meshes.is_empty():
		return
	# What the character looks like tells its size better than its joints do.
	# Bones that control others are often far outside of it.
	var has_mesh := false
	for mesh_instance: MeshInstance3D in meshes:
		source.add_mesh(mesh_instance)
		if mesh_instance.mesh and mesh_instance.skin:
			var box := Model.get_rest_transform(mesh_instance) * mesh_instance.get_aabb()
			_bounds = _bounds.merge(box) if has_mesh else box
			has_mesh = true
