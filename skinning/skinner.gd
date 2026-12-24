class_name Skinner
extends Node
## Binds the model to the rig with automatic weights.

signal finished

# These follow the head completely. Automatic weights would make them pull at
# the whole face.
const UNWEIGHTED_BONES: Array[StringName] = [&"Root", &"LeftEye", &"RightEye", &"Jaw"]

var _busy := false
var _again := false


func is_busy() -> bool:
	return _busy


## Computes the weights on a worker thread and shows the skinned model when
## they are done. A call while busy starts over with the latest joints.
func skin(model: Model, rig: Rig) -> void:
	if _busy:
		_again = true
		return
	_busy = true
	var solver: AutoWeights
	while true:
		_again = false
		solver = _collect(model, rig)
		var task := WorkerThreadPool.add_task(solver.solve)
		while not WorkerThreadPool.is_task_completed(task):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		if not _again:
			break
	_busy = false
	if model.is_loaded() and rig.is_created():
		_apply(solver, model, rig)
	finished.emit()


func _collect(model: Model, rig: Rig) -> AutoWeights:
	var solver := AutoWeights.new()
	for bone in rig.get_bone_count():
		if rig.get_bone_name(bone) not in UNWEIGHTED_BONES:
			solver.add_bone(bone, rig.joint_positions[bone], rig.get_bone_end(bone))
	for mesh_instance in model.get_meshes():
		solver.add_mesh(mesh_instance.mesh, mesh_instance.transform)
	return solver


func _apply(solver: AutoWeights, model: Model, rig: Rig) -> void:
	rig.clear_skin()
	var surface := 0
	for source in model.get_meshes():
		var skinned := MeshInstance3D.new()
		skinned.name = source.name
		skinned.mesh = _add_weights(source.mesh, solver, surface)
		skinned.skin = _create_skin(source.transform, rig)
		rig.meshes.add_child(skinned)
		skinned.skeleton = skinned.get_path_to(rig)
		surface += source.mesh.get_surface_count()


func _add_weights(source: Mesh, solver: AutoWeights, first_surface: int) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.resource_name = source.resource_name
	var source_array := source as ArrayMesh
	if source_array:
		mesh.blend_shape_mode = source_array.blend_shape_mode
		for i in source_array.get_blend_shape_count():
			mesh.add_blend_shape(source_array.get_blend_shape_name(i))
	for i in source.get_surface_count():
		var arrays := source.surface_get_arrays(i)
		arrays[Mesh.ARRAY_BONES] = solver.surface_bones[first_surface + i]
		arrays[Mesh.ARRAY_WEIGHTS] = solver.surface_weights[first_surface + i]
		mesh.add_surface_from_arrays(source.surface_get_primitive_type(i), arrays, source.surface_get_blend_shape_arrays(i))
		mesh.surface_set_material(i, source.surface_get_material(i))
		if source_array:
			mesh.surface_set_name(i, source_array.surface_get_name(i))
	return mesh


# Every bone gets a bind, also the ones without weights. That is what makes
# Godot export them as joints of the skin instead of plain nodes.
func _create_skin(mesh_transform: Transform3D, rig: Rig) -> Skin:
	var skin := Skin.new()
	for bone in rig.get_bone_count():
		skin.add_bind(bone, rig.get_bone_global_rest(bone).affine_inverse() * mesh_transform)
		skin.set_bind_name(bone, rig.get_bone_name(bone))
	return skin
