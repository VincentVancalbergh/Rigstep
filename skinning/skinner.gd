class_name Skinner
extends Node
## Binds the model to the rig, with automatic weights or those of the file.

signal finished

const CUSTOM_FORMATS := (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
		| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) \
		| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
		| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)

var _busy := false
var _again := false
# Keeps the distances, so other reaches do not have to measure them again.
var _solver: AutoWeights


func is_busy() -> bool:
	return _busy


## Computes the weights on a worker thread and shows the skinned model when
## they are done. A call while busy starts over with the latest joints.
func skin(model: Model, rig: Rig) -> void:
	_solver = null
	_run(model, rig)


## Computes the weights again for other reaches, while the joints are the same.
func reweigh(model: Model, rig: Rig) -> void:
	_run(model, rig)


## True when there are automatic weights that [method reweigh] can change.
func can_reweigh() -> bool:
	return _solver != null


## Call this when the skeleton is removed.
func forget() -> void:
	_solver = null


func _run(model: Model, rig: Rig) -> void:
	if _busy:
		_again = true
		return
	_busy = true
	var solver: AutoWeights
	while true:
		_again = false
		var is_measured := _solver != null
		if not is_measured:
			_solver = _collect(model, rig)
		solver = _solver
		solver.set_reaches(rig.bone_reaches)
		var task := WorkerThreadPool.add_task(solver.weigh if is_measured else solver.solve)
		while not WorkerThreadPool.is_task_completed(task):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		if not _again:
			break
	_busy = false
	if model.is_loaded() and rig.is_created():
		_apply(solver.surface_bones, solver.surface_weights, model, rig)
	finished.emit()


## Shows the model with the weights that came with the file.
func skin_from_source(model: Model, rig: Rig) -> void:
	_apply(model.source_rig.surface_bones, model.source_rig.surface_weights, model, rig)


## Keeps the weights, but makes the current joints the rest pose.
func rebind(model: Model, rig: Rig) -> void:
	var sources := model.get_meshes()
	for i in sources.size():
		(rig.meshes.get_child(i) as MeshInstance3D).skin = _create_skin(sources[i].transform, rig)


func _collect(model: Model, rig: Rig) -> AutoWeights:
	var solver := AutoWeights.new()
	for bone in rig.get_bone_count():
		if not rig.unweighted_bones.has(bone):
			var parent := rig.get_bone_parent(bone)
			while parent >= 0 and rig.unweighted_bones.has(parent):
				parent = rig.get_bone_parent(parent)
			solver.add_bone(bone, rig.joint_positions[bone], rig.get_bone_end(bone), parent)
	for mesh_instance in model.get_meshes():
		solver.add_mesh(mesh_instance.mesh, mesh_instance.transform)
	return solver


func _apply(bones: Array[PackedInt32Array], weights: Array[PackedFloat32Array], model: Model, rig: Rig) -> void:
	rig.clear_skin()
	var surface := 0
	for source in model.get_meshes():
		var skinned := MeshInstance3D.new()
		skinned.name = source.name
		skinned.mesh = _add_weights(source.mesh, bones, weights, surface)
		skinned.skin = _create_skin(source.transform, rig)
		rig.meshes.add_child(skinned)
		skinned.skeleton = skinned.get_path_to(rig)
		surface += source.mesh.get_surface_count()


func _add_weights(source: Mesh, bones: Array[PackedInt32Array], weights: Array[PackedFloat32Array], first_surface: int) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.resource_name = source.resource_name
	var source_array := source as ArrayMesh
	if source_array:
		mesh.blend_shape_mode = source_array.blend_shape_mode
		for i in source_array.get_blend_shape_count():
			mesh.add_blend_shape(source_array.get_blend_shape_name(i))
	for i in source.get_surface_count():
		var arrays := source.surface_get_arrays(i)
		arrays[Mesh.ARRAY_BONES] = bones[first_surface + i]
		arrays[Mesh.ARRAY_WEIGHTS] = weights[first_surface + i]
		# Files can have eight bones per vertex instead of four.
		var has_eight: bool = arrays[Mesh.ARRAY_WEIGHTS].size() == arrays[Mesh.ARRAY_VERTEX].size() * 8
		var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if has_eight else 0
		# Texture coordinates after the second set are custom arrays, and Godot
		# has to be told how those are stored.
		if source_array:
			flags |= source_array.surface_get_format(i) & CUSTOM_FORMATS
		mesh.add_surface_from_arrays(source.surface_get_primitive_type(i), arrays, source.surface_get_blend_shape_arrays(i), {}, flags)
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
