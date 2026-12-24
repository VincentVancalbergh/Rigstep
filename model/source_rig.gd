class_name SourceRig
extends RefCounted
## The skeleton and weights that an imported file already had.

var bone_names: PackedStringArray
## Parents always come before their children.
var bone_parents: PackedInt32Array
## Where every bone is while at rest, in world space and without scale.
var bone_rests: Array[Transform3D] = []

## False when the file has a skeleton that does not move any mesh.
var has_weights := false
var has_animations := false
## One entry per surface, in the order in which the meshes were added.
var surface_bones: Array[PackedInt32Array] = []
var surface_weights: Array[PackedFloat32Array] = []

# For every skeleton in the file: its bone indices to the ones used here.
var _bone_maps := {}


func add_skeleton(skeleton: Skeleton3D) -> void:
	var map := {}
	var waiting := Array(skeleton.get_parentless_bones())
	while not waiting.is_empty():
		var bone: int = waiting.pop_front()
		map[bone] = bone_names.size()
		bone_names.append(_get_free_name(skeleton.get_bone_name(bone)))
		bone_parents.append(map.get(skeleton.get_bone_parent(bone), -1))
		bone_rests.append(_without_scale(skeleton.global_transform * skeleton.get_bone_global_rest(bone)))
		waiting.append_array(Array(skeleton.get_bone_children(bone)))
	_bone_maps[skeleton] = map


func add_mesh(source: MeshInstance3D) -> void:
	var skeleton := source.get_node_or_null(source.skeleton) as Skeleton3D
	var binds := PackedInt32Array()
	if source.skin and skeleton:
		for bind in source.skin.get_bind_count():
			binds.append(_bone_maps[skeleton][get_bind_bone(source.skin, bind, skeleton)])
	for surface in source.mesh.get_surface_count():
		var arrays := source.mesh.surface_get_arrays(surface)
		if not binds.is_empty() and arrays[Mesh.ARRAY_WEIGHTS] != null:
			has_weights = true
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			for i in bones.size():
				bones[i] = binds[bones[i]]
			surface_bones.append(bones)
			surface_weights.append(arrays[Mesh.ARRAY_WEIGHTS])
		else:
			_add_rigid_surface(arrays[Mesh.ARRAY_VERTEX].size(), _get_attached_bone(source))


## Bones that move at least one vertex.
func get_weighted_bones() -> Dictionary:
	var weighted := {}
	for surface in surface_bones.size():
		var bones := surface_bones[surface]
		var weights := surface_weights[surface]
		for i in bones.size():
			if weights[i] > 0.0:
				weighted[bones[i]] = true
	return weighted


static func get_bind_bone(skin: Skin, bind: int, skeleton: Skeleton3D) -> int:
	var bind_name := skin.get_bind_name(bind)
	return skin.get_bind_bone(bind) if bind_name.is_empty() else skeleton.find_bone(bind_name)


# A mesh without weights, such as a sword in a hand, follows a single bone.
func _add_rigid_surface(vertex_count: int, bone: int) -> void:
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	bones.resize(vertex_count * 4)
	weights.resize(vertex_count * 4)
	for i in range(0, bones.size(), 4):
		bones[i] = bone
		weights[i] = 1.0
	surface_bones.append(bones)
	surface_weights.append(weights)


func _get_attached_bone(node: Node) -> int:
	while node:
		var attachment := node as BoneAttachment3D
		if attachment and _bone_maps.has(attachment.get_parent()):
			var skeleton: Skeleton3D = attachment.get_parent()
			return _bone_maps[skeleton].get(skeleton.find_bone(attachment.bone_name), 0)
		node = node.get_parent()
	return 0


func _get_free_name(wanted: String) -> String:
	var free_name := wanted
	var number := 2
	while free_name in bone_names:
		free_name = "%s_%d" % [wanted, number]
		number += 1
	return free_name


func _without_scale(pose: Transform3D) -> Transform3D:
	if pose.basis.determinant() < 0.0:
		pose.basis.x = -pose.basis.x
	return pose.orthonormalized()
