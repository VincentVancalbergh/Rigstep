class_name RigExporter
## Writes the rigged model to a glTF or GLB file.


static func save(rig: Rig, path: String) -> Error:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var scene := create_scene(rig, path.get_file().get_basename())
	var error := document.append_from_scene(scene, state)
	if error == OK:
		error = document.write_to_filesystem(state, path)
	# The skeleton is only read while writing.
	scene.free()
	return error


## Returns the contents of a GLB file, which are empty when that fails. This can
## run on a worker thread, with a scene from [method create_scene].
static func create_file(scene: Node3D) -> PackedByteArray:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var data := PackedByteArray()
	if document.append_from_scene(scene, state) == OK:
		data = document.generate_buffer(state)
	return data


## A clean scene with only a skeleton and its meshes, without the editing handles.
static func create_scene(rig: Rig, scene_name: String) -> Node3D:
	var root := Node3D.new()
	root.name = scene_name
	var skeleton := Skeleton3D.new()
	skeleton.name = "Skeleton3D"
	root.add_child(skeleton)
	skeleton.owner = root
	for bone in rig.get_bone_count():
		skeleton.add_bone(rig.get_bone_name(bone))
		skeleton.set_bone_parent(bone, rig.get_bone_parent(bone))
		skeleton.set_bone_rest(bone, rig.get_bone_rest(bone))
	skeleton.reset_bone_poses()
	for source: MeshInstance3D in rig.meshes.get_children():
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.name = source.name
		mesh_instance.mesh = source.mesh
		mesh_instance.skin = source.skin
		skeleton.add_child(mesh_instance)
		mesh_instance.owner = root
		mesh_instance.skeleton = NodePath("..")
	return root
